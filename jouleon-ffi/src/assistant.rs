//! Mapping between the assistant API of [`crate::api`] and `jouleon_ai::assistant` /
//! `jouleon_llm`: backend construction from the settings DTO, event conversion (UTF-8 byte
//! offsets of the number guard → UTF-16 indices for Dart) and the session lock. No logic beyond
//! mapping; the conversation loop, tool calls and the guard are in `jouleon-ai`.

use std::sync::{Arc, Mutex};

use jouleon_ai::assistant::{
    eval, Assistant, AssistantConfig, AssistantError, AssistantEvent, CancelHandle, Language,
    PastTurn, UnverifiedNumber,
};
use jouleon_ai::{tools::ToolSpec, ChatMessage, GenerateOptions, LlmBackend, LlmError, ModelTurn};
use jouleon_llm::{prompted, protocol};

use crate::api::{
    AssistantBackendKind, AssistantConfigDto, AssistantEventDto, AssistantEventKind,
    ExamplePromptDto, ModelFilePartDto, RecommendedModelDto, UnverifiedNumberDto,
};
use crate::dart_calls::{ChatPromptDto, ChatPromptMessageDto, ChatReplyDto};

/// State behind [`crate::api::AssistantSession`].
pub(crate) struct Session {
    /// The conversation; locked for the whole of one message.
    assistant: Mutex<Assistant>,
    /// Cancels the running message without the lock.
    cancel: CancelHandle,
    pub(crate) backend_name: String,
    pub(crate) is_local: bool,
}

impl Session {
    pub(crate) fn new(backend: Box<dyn LlmBackend>, config: AssistantConfig) -> Self {
        Self::from_assistant(Assistant::new(backend, config))
    }

    pub(crate) fn from_assistant(assistant: Assistant) -> Self {
        Self {
            cancel: assistant.cancel_handle(),
            backend_name: assistant.backend_name().to_string(),
            is_local: assistant.is_local(),
            assistant: Mutex::new(assistant),
        }
    }

    fn lock(&self) -> std::sync::MutexGuard<'_, Assistant> {
        // A panic in a previous turn leaves the conversation usable (it was rolled back or
        // complete); do not poison the session for good.
        self.assistant.lock().unwrap_or_else(|p| p.into_inner())
    }

    /// Runs one message; `emit` returns `false` when the receiver is gone (cancels the turn).
    pub(crate) fn send(&self, text: &str, emit: &mut dyn FnMut(AssistantEventDto) -> bool) {
        // The result is reported through the events (Answer / Error) as well.
        let _ = self.lock().run_turn(text, &mut |e| emit(event(e)));
    }

    pub(crate) fn cancel(&self) {
        self.cancel.cancel();
    }

    /// `jouleon_ai::assistant::Assistant::set_project` with the parsed `.jouleon` text; waits
    /// for a running message to end (the lock), so the next message sees the new project.
    pub(crate) fn set_project(&self, json: Option<&str>) -> Result<(), String> {
        let value = json
            .map(serde_json::from_str::<serde_json::Value>)
            .transpose()
            .map_err(|e| format!("invalid project JSON: {e}"))?;
        self.lock().set_project(value)
    }

    /// `jouleon_ai::assistant::Assistant::set_app_host`; waits for a running message.
    pub(crate) fn set_app_host(&self, host: Box<dyn jouleon_ai::app_actions::AppHost>) {
        self.lock().set_app_host(Some(Arc::from(host)));
    }

    /// `jouleon_ai::assistant::Assistant::restore`; waits for a running message.
    pub(crate) fn restore(&self, turns: &[PastTurn]) {
        self.lock().restore(turns);
    }

    /// The project set by [`Session::set_project`] or by an app action, if any.
    #[cfg(test)]
    pub(crate) fn project(&self) -> Option<serde_json::Value> {
        self.lock().project().cloned()
    }

    pub(crate) fn reset(&self) {
        self.cancel.cancel();
        self.lock().reset();
    }
}

/// Builds the backend and assistant settings of `config`.
pub(crate) fn create(config: &AssistantConfigDto) -> Result<Session, String> {
    let language = Language::from_code(&config.language)
        .ok_or_else(|| format!("unsupported assistant language: {}", config.language))?;
    let (backend, assistant_config): (Box<dyn LlmBackend>, AssistantConfig) = match config.backend {
        AssistantBackendKind::Off => return Err("the assistant is off".into()),
        AssistantBackendKind::Local => (local_backend(config)?, AssistantConfig::local(language)),
        AssistantBackendKind::Cloud => (cloud_backend(config)?, AssistantConfig::cloud(language)),
    };
    Ok(Session::new(backend, assistant_config))
}

#[cfg(not(any(target_os = "ios", target_arch = "wasm32")))]
fn local_backend(config: &AssistantConfigDto) -> Result<Box<dyn LlmBackend>, String> {
    use jouleon_llm::local::{LocalBackend, LocalOptions};
    let path = config
        .model_path
        .as_deref()
        .filter(|p| !p.trim().is_empty())
        .ok_or("no model file selected")?;
    let defaults = LocalOptions::default();
    let options = LocalOptions {
        n_ctx: if config.n_ctx == 0 {
            defaults.n_ctx
        } else {
            config.n_ctx
        },
        n_threads: config.n_threads,
        ..defaults
    };
    let backend = LocalBackend::load(path, options).map_err(|e| e.to_string())?;
    Ok(Box::new(backend))
}

#[cfg(any(target_os = "ios", target_arch = "wasm32"))]
fn local_backend(_config: &AssistantConfigDto) -> Result<Box<dyn LlmBackend>, String> {
    Err("local models are not available on this platform yet".into())
}

/// A session whose model is provided by the platform (Gemini Nano through Android AICore,
/// V11-AND-02) and reached through `generate`, which blocks this worker thread until the Dart
/// side answers. Compact tool set and the first tool call required, as for local GGUF models; a
/// model with a small `token_limit` gets fewer tools (`Assistant::fit_context`).
pub(crate) fn create_platform(
    language: &str,
    model_name: &str,
    token_limit: Option<u32>,
    generate: Box<jouleon_llm::prompted::GenerateFn>,
) -> Result<Session, String> {
    let language = Language::from_code(language)
        .ok_or_else(|| format!("unsupported assistant language: {language}"))?;
    let backend =
        jouleon_llm::prompted::PromptedBackend::new(format!("local: {model_name}"), generate);
    let session = Session::new(Box::new(backend), AssistantConfig::local(language));
    if let Some(tokens) = token_limit {
        session.lock().fit_context(tokens);
    }
    Ok(session)
}

/// A session on the user's own, signed-in Claude Code CLI (issue #341: Claude subscription
/// instead of an API key), reached through `generate`, which runs `claude -p` in Dart. The
/// conversation goes to Anthropic, so the backend is not local and needs `cloud_consent`, like
/// the API-key backend; full tool set and cloud limits ([`AssistantConfig::cloud`]).
pub(crate) fn create_claude_code(
    language: &str,
    model: &str,
    cloud_consent: bool,
    generate: Box<jouleon_llm::prompted::GenerateFn>,
) -> Result<Session, String> {
    let language = Language::from_code(language)
        .ok_or_else(|| format!("unsupported assistant language: {language}"))?;
    if !cloud_consent {
        return Err("the cloud assistant needs your consent (Settings → Assistant → Cloud)".into());
    }
    let model = model.trim();
    let name = if model.is_empty() {
        "cloud: Claude Code (subscription)".to_string()
    } else {
        format!("cloud: {model} (Claude Code, subscription)")
    };
    let backend = jouleon_llm::prompted::PromptedBackend::remote(name, generate);
    Ok(Session::new(
        Box::new(backend),
        AssistantConfig::cloud(language),
    ))
}

/// Runs the chat model of [`create_chat`] for one request; blocks until it has replied.
pub(crate) type ChatFn = dyn Fn(ChatPromptDto) -> ChatReplyDto + Send;

/// A chat model outside Rust that takes a grammar (WebLLM in the web demo): the messages, the
/// grammar and the reply format are those of the local GGUF backend ([`protocol`]).
struct ChatBackend {
    name: String,
    generate: Box<ChatFn>,
}

impl LlmBackend for ChatBackend {
    fn name(&self) -> &str {
        &self.name
    }

    fn is_local(&self) -> bool {
        true
    }

    fn next_turn(
        &mut self,
        messages: &[ChatMessage],
        tools: &[ToolSpec],
        options: &GenerateOptions,
        on_token: &mut dyn FnMut(&str) -> bool,
    ) -> Result<ModelTurn, LlmError> {
        let reply = (self.generate)(ChatPromptDto {
            messages: protocol::render_conversation(messages, tools)
                .into_iter()
                .map(|m| ChatPromptMessageDto {
                    role: m.role.to_string(),
                    content: m.content,
                })
                .collect(),
            grammar: protocol::grammar_for(tools, options.require_tool_call),
            max_tokens: options.max_tokens,
            temperature: options.temperature,
        });
        if reply.cancelled {
            return Err(LlmError::Cancelled);
        }
        if let Some(e) = reply.error {
            return Err(LlmError::Backend(e));
        }
        let turn = prompted::parse_reply(
            &reply.text,
            protocol::tool_calls_so_far(messages) + 1,
            options.require_tool_call,
        )?;
        if !turn.text.is_empty() && !on_token(&turn.text) {
            return Err(LlmError::Cancelled);
        }
        Ok(turn)
    }
}

/// A session on a chat model that runs on this device outside Rust and takes a grammar, reached
/// through `generate`. Compact tool set and the first tool call required, as for local GGUF
/// models; a small `token_limit` gets fewer tools (`Assistant::fit_context`).
pub(crate) fn create_chat(
    language: &str,
    model_name: &str,
    token_limit: u32,
    generate: Box<ChatFn>,
) -> Result<Session, String> {
    let language = Language::from_code(language)
        .ok_or_else(|| format!("unsupported assistant language: {language}"))?;
    let backend = ChatBackend {
        name: format!("local: {model_name}"),
        generate,
    };
    let session = Session::new(Box::new(backend), AssistantConfig::local(language));
    session.lock().fit_context(token_limit);
    Ok(session)
}

/// Runs `future` to completion on the current thread (the bridge's worker thread), parking it
/// between polls. Used for the Dart callback of [`create_platform`]; no async runtime needed.
pub(crate) fn block_on<F: std::future::Future>(future: F) -> F::Output {
    use std::task::{Context, Poll, Wake, Waker};

    struct Unpark(std::thread::Thread);
    impl Wake for Unpark {
        fn wake(self: Arc<Self>) {
            self.0.unpark();
        }
    }

    // Box::pin, not `pin!`: the macro expands to `super let`, which the bridge codegen cannot parse.
    // (Clippy before 1.101 does not know the second lint.)
    #[allow(unknown_lints, clippy::unnecessary_box_pin)]
    let mut future = Box::pin(future);
    let waker = Waker::from(Arc::new(Unpark(std::thread::current())));
    let mut cx = Context::from_waker(&waker);
    loop {
        if let Poll::Ready(v) = future.as_mut().poll(&mut cx) {
            return v;
        }
        std::thread::park();
    }
}

#[cfg(not(target_arch = "wasm32"))]
pub(crate) fn cloud_backend(config: &AssistantConfigDto) -> Result<Box<dyn LlmBackend>, String> {
    use jouleon_llm::cloud::{CloudBackend, CloudConsent, CloudOptions};
    let consent = if config.cloud_consent {
        CloudConsent::UserOptedIn
    } else {
        CloudConsent::NotGiven
    };
    let defaults = CloudOptions::default();
    let options = CloudOptions {
        api_key: config.cloud_api_key.clone().unwrap_or_default(),
        model: config
            .cloud_model
            .as_deref()
            .map(str::trim)
            .filter(|m| !m.is_empty())
            .map(str::to_string)
            .unwrap_or(defaults.model.clone()),
        ..defaults
    };
    let backend = CloudBackend::new(consent, options).map_err(|e| e.to_string())?;
    Ok(Box::new(backend))
}

/// The web demo has no cloud assistant: no HTTPS client in the browser build. Its assistant runs a
/// language model in the browser (`docs/web-demo.md`).
#[cfg(target_arch = "wasm32")]
pub(crate) fn cloud_backend(_config: &AssistantConfigDto) -> Result<Box<dyn LlmBackend>, String> {
    Err("the cloud assistant is only available in the desktop and Android app".into())
}

/// UTF-16 index of the UTF-8 byte offset `byte` in `s` (clamped to the string; an offset inside
/// a character counts up to the start of that character).
pub(crate) fn utf16_index(s: &str, byte: usize) -> u32 {
    let mut b = byte.min(s.len());
    while !s.is_char_boundary(b) {
        b -= 1;
    }
    u32::try_from(s[..b].encode_utf16().count()).unwrap_or(u32::MAX)
}

fn unverified(answer: &str, n: &UnverifiedNumber) -> UnverifiedNumberDto {
    UnverifiedNumberDto {
        text: n.text.clone(),
        value: n.value,
        start: utf16_index(answer, n.start),
        end: utf16_index(answer, n.end),
    }
}

fn pretty(v: &serde_json::Value) -> String {
    serde_json::to_string_pretty(v).unwrap_or_else(|_| v.to_string())
}

fn empty(kind: AssistantEventKind) -> AssistantEventDto {
    AssistantEventDto {
        kind,
        text: String::new(),
        tool_call_id: String::new(),
        tool_name: String::new(),
        json: String::new(),
        tool_error: false,
        unverified_numbers: Vec::new(),
    }
}

/// The DTO of one assistant event.
pub(crate) fn event(e: AssistantEvent) -> AssistantEventDto {
    match e {
        AssistantEvent::Token(text) => AssistantEventDto {
            text,
            ..empty(AssistantEventKind::Token)
        },
        AssistantEvent::ToolCallStarted {
            id,
            name,
            arguments,
        } => AssistantEventDto {
            tool_call_id: id,
            tool_name: name,
            json: pretty(&arguments),
            ..empty(AssistantEventKind::ToolCallStarted)
        },
        AssistantEvent::ToolCallFinished { id, name, result } => {
            let (json, tool_error) = match result {
                Ok(v) => (pretty(&v), false),
                Err(e) => (e, true),
            };
            AssistantEventDto {
                tool_call_id: id,
                tool_name: name,
                json,
                tool_error,
                ..empty(AssistantEventKind::ToolCallFinished)
            }
        }
        AssistantEvent::Answer {
            text,
            unverified_numbers,
        } => AssistantEventDto {
            unverified_numbers: unverified_numbers
                .iter()
                .map(|n| unverified(&text, n))
                .collect(),
            text,
            ..empty(AssistantEventKind::Answer)
        },
        AssistantEvent::Retry { reason } => AssistantEventDto {
            text: reason,
            ..empty(AssistantEventKind::Retry)
        },
        AssistantEvent::Error(AssistantError::Cancelled) => empty(AssistantEventKind::Cancelled),
        AssistantEvent::Error(e) => AssistantEventDto {
            text: e.to_string(),
            ..empty(AssistantEventKind::Error)
        },
    }
}

pub(crate) fn recommended_models() -> Vec<RecommendedModelDto> {
    jouleon_llm::models::recommended_models()
        .iter()
        .map(|m| RecommendedModelDto {
            id: m.id.into(),
            name: m.name.into(),
            file_name: m.file_name.into(),
            url: m.url.into(),
            sha256: m.sha256.map(str::to_string),
            size_bytes: m.size_bytes,
            licence: m.licence.into(),
            min_ram_bytes: m.min_ram_bytes,
            extra_parts: m
                .extra_parts
                .iter()
                .map(|p| ModelFilePartDto {
                    file_name: p.file_name.into(),
                    url: p.url.into(),
                    sha256: p.sha256.into(),
                    size_bytes: p.size_bytes,
                })
                .collect(),
            total_size_bytes: m.total_size_bytes(),
        })
        .collect()
}

pub(crate) fn example_prompts() -> Result<Vec<ExamplePromptDto>, String> {
    Ok(eval::builtin_prompts()?
        .into_iter()
        .map(|p| ExamplePromptDto {
            id: p.id,
            language: p.language.code().into(),
            prompt: p.prompt,
        })
        .collect())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::api::{self, AssistantSession};
    use jouleon_ai::assistant::{ScriptedBackend, ScriptedTurn};
    use serde_json::json;

    fn config(backend: AssistantBackendKind) -> AssistantConfigDto {
        AssistantConfigDto {
            backend,
            model_path: None,
            n_ctx: 0,
            n_threads: 0,
            cloud_api_key: None,
            cloud_model: None,
            language: "de".into(),
            cloud_consent: false,
        }
    }

    fn session(turns: Vec<ScriptedTurn>) -> AssistantSession {
        AssistantSession {
            inner: Session::new(
                Box::new(ScriptedBackend::new(turns)),
                AssistantConfig::local(Language::English),
            ),
        }
    }

    /// The platform backend (Gemini Nano on Android): the Rust loop runs the tool the platform
    /// model chose and passes its result back; the answer is checked by the number guard.
    #[test]
    fn platform_session_runs_tools_through_the_rust_loop() {
        let calls = std::sync::Arc::new(std::sync::Mutex::new(Vec::<String>::new()));
        let seen = calls.clone();
        let generate = move |r: &jouleon_llm::prompted::PromptRequest| {
            let mut seen = seen.lock().unwrap();
            seen.push(r.prompt.clone());
            Ok(if seen.len() == 1 {
                "```json\n{\"tool\": \"list_components\", \"arguments\": {}}\n```".to_string()
            } else {
                "{\"answer\": \"Die Bibliothek ist geladen.\"}".to_string()
            })
        };
        let s = AssistantSession {
            inner: create_platform("de", "Gemini Nano (stabil)", None, Box::new(generate)).unwrap(),
        };
        assert_eq!(s.backend_name(), "local: Gemini Nano (stabil)");
        assert!(s.is_local());
        let events = send(&s, "Welche Bauteile gibt es?");
        let kinds: Vec<_> = events.iter().map(|e| e.kind).collect();
        assert!(kinds.contains(&AssistantEventKind::ToolCallStarted));
        let finished = events
            .iter()
            .find(|e| e.kind == AssistantEventKind::ToolCallFinished)
            .unwrap();
        assert_eq!(finished.tool_name, "list_components");
        assert!(!finished.tool_error, "{}", finished.json);
        assert_eq!(events.last().unwrap().kind, AssistantEventKind::Answer);
        assert_eq!(events.last().unwrap().text, "Die Bibliothek ist geladen.");
        let prompts = calls.lock().unwrap();
        assert_eq!(prompts.len(), 2);
        assert!(prompts[1].contains("Tool result for call_1 (list_components)"));
        assert!(create_platform("xx", "m", None, Box::new(|_: &_| Ok(String::new()))).is_err());
    }

    /// The platform model operates the app like every other model, also with the 4 000 tokens of
    /// Gemini Nano on many phones (jouleon/jouleon#384).
    #[test]
    fn platform_session_operates_the_app_in_a_small_context() {
        use jouleon_ai::app_actions::HeadlessApp;
        let prompts = std::sync::Arc::new(std::sync::Mutex::new(Vec::<usize>::new()));
        let seen = prompts.clone();
        let generate = move |r: &jouleon_llm::prompted::PromptRequest| {
            assert!(r.system.contains("app_open_view"));
            assert!(!r.system.contains("magnetics_losses"));
            assert!(r.max_tokens <= 512);
            let mut seen = seen.lock().unwrap();
            seen.push(r.system.chars().count() + r.prompt.chars().count());
            Ok(if seen.len() == 1 {
                "{\"tool\": \"app_new_project\", \"arguments\": {\"template\": \"buck\"}}"
                    .to_string()
            } else {
                "{\"answer\": \"Das Projekt ist offen.\"}".to_string()
            })
        };
        let s = AssistantSession {
            inner: create_platform("de", "m", Some(4_000), Box::new(generate)).unwrap(),
        };
        s.inner.set_app_host(Box::new(HeadlessApp::new(None)));
        let events = send(&s, "Neuer Tiefsetzsteller");
        let finished = events
            .iter()
            .find(|e| e.kind == AssistantEventKind::ToolCallFinished)
            .unwrap();
        assert_eq!(finished.tool_name, "app_new_project");
        assert!(!finished.tool_error, "{}", finished.json);
        assert_eq!(events.last().unwrap().text, "Das Projekt ist offen.");
        // About 3.5 characters per token, and 512 tokens for the reply.
        let longest = *prompts.lock().unwrap().iter().max().unwrap();
        assert!(longest <= 12_200, "{longest} characters");
    }

    fn chat_reply(text: &str) -> ChatReplyDto {
        ChatReplyDto {
            text: text.into(),
            error: None,
            cancelled: false,
        }
    }

    /// The model in the browser gets chat messages and a grammar and operates the app.
    #[test]
    fn chat_session_gets_messages_and_a_grammar() {
        use jouleon_ai::app_actions::HeadlessApp;
        let seen = std::sync::Arc::new(Mutex::new(Vec::<ChatPromptDto>::new()));
        let log = seen.clone();
        let generate = move |p: ChatPromptDto| {
            let mut log = log.lock().unwrap();
            log.push(p);
            chat_reply(if log.len() == 1 {
                "{\"tool\": \"app_new_project\", \"arguments\": {\"template\": \"buck\"}}"
            } else {
                "{\"answer\": \"Das Projekt ist offen.\"}"
            })
        };
        let s = AssistantSession {
            inner: create_chat("de", "MiniCPM5 2B", 6_000, Box::new(generate)).unwrap(),
        };
        assert_eq!(s.backend_name(), "local: MiniCPM5 2B");
        assert!(s.is_local());
        s.inner.set_app_host(Box::new(HeadlessApp::new(None)));
        let events = send(&s, "Neuer Tiefsetzsteller");
        let finished = events
            .iter()
            .find(|e| e.kind == AssistantEventKind::ToolCallFinished)
            .unwrap();
        assert!(!finished.tool_error, "{}", finished.json);
        assert_eq!(events.last().unwrap().text, "Das Projekt ist offen.");
        let seen = seen.lock().unwrap();
        let roles = |p: &ChatPromptDto| -> Vec<String> {
            p.messages.iter().map(|m| m.role.clone()).collect()
        };
        assert_eq!(roles(&seen[0]), ["system", "user"]);
        assert_eq!(roles(&seen[1]), ["system", "user", "assistant", "user"]);
        assert!(seen[0].messages[0].content.contains("app_new_project"));
        assert!(!seen[0].messages[0].content.contains("magnetics_losses"));
        // The first reply must be a tool call, a later one may be the answer.
        let root = |p: &ChatPromptDto| p.grammar.lines().next().unwrap().to_string();
        assert!(!root(&seen[0]).contains("answer"), "{}", root(&seen[0]));
        assert!(root(&seen[1]).contains("answer"), "{}", root(&seen[1]));
        assert!(create_chat("xx", "m", 6_000, Box::new(|_| chat_reply(""))).is_err());
    }

    #[test]
    fn chat_session_reports_errors_and_cancelling() {
        let last = |reply: ChatReplyDto| {
            let s = AssistantSession {
                inner: create_chat("en", "m", 6_000, Box::new(move |_| reply.clone())).unwrap(),
            };
            send(&s, "Hi").pop().unwrap()
        };
        let e = last(ChatReplyDto {
            error: Some("GPU device lost".into()),
            ..chat_reply("")
        });
        assert_eq!(e.kind, AssistantEventKind::Error);
        assert!(e.text.contains("GPU device lost"), "{}", e.text);
        // The text of a stopped generation is a piece of JSON; it is not an error.
        let e = last(ChatReplyDto {
            cancelled: true,
            ..chat_reply("{\"answer\": \"The l")
        });
        assert_eq!(e.kind, AssistantEventKind::Cancelled);
    }

    #[test]
    fn platform_errors_end_the_turn_with_an_error_event() {
        let s = AssistantSession {
            inner: create_platform("de", "m", None, Box::new(|_: &_| Err("AICore busy".into())))
                .unwrap(),
        };
        let events = send(&s, "Hallo");
        let last = events.last().unwrap();
        assert_eq!(last.kind, AssistantEventKind::Error);
        assert!(last.text.contains("AICore busy"), "{}", last.text);
    }

    /// Claude Code (issue #341): same Rust loop, but not local, full tool set, and only with
    /// the cloud consent.
    #[test]
    fn claude_code_session_is_cloud_and_needs_consent() {
        let generate =
            |_: &jouleon_llm::prompted::PromptRequest| Ok("{\"answer\": \"Hallo.\"}".to_string());
        let s = AssistantSession {
            inner: create_claude_code("en", "claude-opus-5-5", true, Box::new(generate)).unwrap(),
        };
        assert!(!s.is_local());
        assert_eq!(
            s.backend_name(),
            "cloud: claude-opus-5-5 (Claude Code, subscription)"
        );
        let events = send(&s, "Hi");
        assert_eq!(events.last().unwrap().kind, AssistantEventKind::Answer);
        assert_eq!(events.last().unwrap().text, "Hallo.");
        match create_claude_code("en", "m", false, Box::new(generate)) {
            Err(e) => assert!(e.contains("consent"), "{e}"),
            Ok(_) => panic!("created without consent"),
        }
        assert!(create_claude_code("xx", "m", true, Box::new(generate)).is_err());
    }

    #[test]
    fn claude_code_prompt_lists_the_full_tool_set() {
        let seen = std::sync::Arc::new(std::sync::Mutex::new(String::new()));
        let s2 = seen.clone();
        let generate = move |r: &jouleon_llm::prompted::PromptRequest| {
            *s2.lock().unwrap() = r.system.clone();
            Ok("{\"answer\": \"ok\"}".to_string())
        };
        let s = AssistantSession {
            inner: create_claude_code("en", "m", true, Box::new(generate)).unwrap(),
        };
        send(&s, "Hi");
        let system = seen.lock().unwrap().clone();
        // A tool of the full set that the compact set of small local models leaves out.
        let full = jouleon_ai::assistant::ToolSet::Full.specs();
        let extra = full
            .iter()
            .find(|t| !jouleon_ai::assistant::COMPACT_TOOLS.contains(&t.name))
            .expect("full set has more tools than the compact set");
        assert!(system.contains(extra.name), "{} missing", extra.name);
    }

    #[test]
    fn block_on_waits_for_a_future_woken_from_another_thread() {
        use std::sync::mpsc::{channel, Receiver, Sender};
        use std::task::{Context, Poll};
        struct Recv(Receiver<u32>, Option<Sender<u32>>);
        impl std::future::Future for Recv {
            type Output = u32;
            fn poll(mut self: std::pin::Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<u32> {
                if let Ok(v) = self.0.try_recv() {
                    return Poll::Ready(v);
                }
                if let Some(tx) = self.1.take() {
                    let waker = cx.waker().clone();
                    std::thread::spawn(move || {
                        std::thread::sleep(std::time::Duration::from_millis(20));
                        tx.send(7).unwrap();
                        waker.wake();
                    });
                }
                Poll::Pending
            }
        }
        let (tx, rx) = channel();
        assert_eq!(block_on(Recv(rx, Some(tx))), 7);
    }

    fn send(s: &AssistantSession, text: &str) -> Vec<AssistantEventDto> {
        let mut events = Vec::new();
        s.inner.send(text, &mut |e| {
            events.push(e);
            true
        });
        events
    }

    #[test]
    fn utf16_indices_of_byte_offsets() {
        // "µ" is 2 bytes / 1 UTF-16 unit, "😀" 4 bytes / 2 units.
        let s = "a µ😀 12 W";
        assert_eq!(utf16_index(s, 0), 0);
        assert_eq!(utf16_index(s, 2), 2); // start of µ
        assert_eq!(utf16_index(s, 4), 3); // start of 😀
        assert_eq!(utf16_index(s, 8), 5); // after 😀
        assert_eq!(utf16_index(s, 9), 6); // "12"
        assert_eq!(utf16_index(s, 5), 3); // inside 😀: start of it
        assert_eq!(utf16_index(s, 100), 10); // clamped to the end
    }

    #[test]
    fn off_and_unconfigured_backends_are_refused() {
        assert!(api::assistant_create(config(AssistantBackendKind::Off)).is_err());
        // No model file.
        assert!(api::assistant_create(config(AssistantBackendKind::Local)).is_err());
        let mut c = config(AssistantBackendKind::Local);
        c.model_path = Some("/does/not/exist.gguf".into());
        let e = api::assistant_create(c).err().unwrap();
        assert!(e.contains("not found"), "{e}");
        // Cloud without the opt-in, even with a key.
        let mut c = config(AssistantBackendKind::Cloud);
        c.cloud_api_key = Some("sk-test".into());
        let e = api::assistant_create(c.clone()).err().unwrap();
        assert!(e.contains("not authorised"), "{e}");
        // Cloud with the opt-in but without a key.
        c.cloud_consent = true;
        c.cloud_api_key = None;
        assert!(api::assistant_create(c).is_err());
        let mut c = config(AssistantBackendKind::Cloud);
        c.language = "fr".into();
        assert!(api::assistant_create(c).is_err());
    }

    #[test]
    fn cloud_session_with_consent_is_not_local() {
        let mut c = config(AssistantBackendKind::Cloud);
        c.cloud_api_key = Some("sk-test".into());
        c.cloud_consent = true;
        let s = api::assistant_create(c).unwrap();
        assert!(!s.is_local());
        assert!(
            s.backend_name().contains("claude-opus-5-5"),
            "{}",
            s.backend_name()
        );
    }

    #[test]
    fn events_of_a_turn_with_a_tool_call() {
        let args = json!({ "v_in": 48, "v_out": 12, "i_out": 20, "i_ripple": 4, "f_sw": 200000,
            "high_side": "example-si-100v", "low_side": "example-si-100v",
            "r_th_case_ambient": 2 });
        let s = session(vec![
            ScriptedTurn::call("buck_losses", args),
            // 99999 W is in no tool result: the guard flags it.
            ScriptedTurn::text("Result: µ 99999 W."),
        ]);
        assert!(s.is_local());
        let events = send(&s, "Buck losses?");
        let kinds: Vec<_> = events.iter().map(|e| e.kind).collect();
        assert_eq!(
            kinds.first(),
            Some(&AssistantEventKind::ToolCallStarted),
            "{kinds:?}"
        );
        let started = &events[0];
        assert_eq!(started.tool_name, "buck_losses");
        assert!(started.json.contains("\"v_in\": 48"), "{}", started.json);
        let finished = events
            .iter()
            .find(|e| e.kind == AssistantEventKind::ToolCallFinished)
            .unwrap();
        assert!(!finished.tool_error);
        assert_eq!(finished.tool_call_id, started.tool_call_id);
        // The tool result as the shared tool returns it, pretty-printed.
        let expected =
            jouleon_ai::tools::call("buck_losses", &serde_json::from_str(&started.json).unwrap())
                .unwrap();
        assert_eq!(
            serde_json::from_str::<serde_json::Value>(&finished.json).unwrap(),
            expected
        );
        let answer = events.last().unwrap();
        assert_eq!(answer.kind, AssistantEventKind::Answer);
        assert_eq!(answer.text, "Result: µ 99999 W.");
        assert_eq!(answer.unverified_numbers.len(), 1);
        let n = &answer.unverified_numbers[0];
        // UTF-16 indices: "Result: µ " is 10 units.
        let units: Vec<u16> = answer.text.encode_utf16().collect();
        let flagged = String::from_utf16(&units[n.start as usize..n.end as usize]).unwrap();
        assert_eq!(flagged, n.text);
        assert!(flagged.starts_with("99999"));
    }

    #[test]
    fn the_open_project_is_evaluated_without_the_model_sending_it() {
        // The project the app passes: the format-7 example with an embedded component, as
        // `project_file_to_json` writes it.
        let file = api::project_file_from_json(
            include_str!("../tests/shared/examples/projects/user-component.jouleon").into(),
        )
        .unwrap();
        let json = api::project_file_to_json(file.clone()).unwrap();
        let s = session(vec![
            ScriptedTurn::call("evaluate_project", json!({})),
            ScriptedTurn::text("Done."),
        ]);
        api::assistant_set_project(&s, Some(json.clone())).unwrap();
        assert_eq!(
            s.inner.project().unwrap()["name"],
            serde_json::Value::from(file.project.name.clone())
        );
        let events = send(&s, "Verluste dieses Projekts?");
        let finished = events
            .iter()
            .find(|e| e.kind == AssistantEventKind::ToolCallFinished)
            .unwrap();
        assert!(!finished.tool_error, "{}", finished.json);
        // Same tool, same project passed explicitly: same result.
        let expected = jouleon_ai::tools::call(
            "evaluate_project",
            &json!({ "project": serde_json::from_str::<serde_json::Value>(&json).unwrap() }),
        )
        .unwrap();
        assert_eq!(
            serde_json::from_str::<serde_json::Value>(&finished.json).unwrap(),
            expected
        );
        // Invalid text keeps the previous project; None clears it.
        assert!(api::assistant_set_project(&s, Some("{".into())).is_err());
        assert!(s.inner.project().is_some());
        api::assistant_set_project(&s, None).unwrap();
        assert!(s.inner.project().is_none());
    }

    #[test]
    fn cancel_and_reset() {
        let s = session(vec![ScriptedTurn::text("one"), ScriptedTurn::text("two")]);
        // A receiver that is gone cancels the turn.
        let mut events = Vec::new();
        s.inner.send("hi", &mut |e| {
            events.push(e);
            false
        });
        assert_eq!(events.last().unwrap().kind, AssistantEventKind::Cancelled);
        api::assistant_reset(&s);
        api::assistant_cancel(&s); // idle: no effect on the next message
        let events = send(&s, "hi");
        assert_eq!(events.last().unwrap().kind, AssistantEventKind::Answer);
    }

    #[test]
    fn tool_errors_and_step_limit_are_reported() {
        let s = session(vec![ScriptedTurn::call("no_such_tool", json!({}))]);
        let events = send(&s, "x");
        let finished = events
            .iter()
            .find(|e| e.kind == AssistantEventKind::ToolCallFinished)
            .unwrap();
        assert!(finished.tool_error);
        assert!(finished.json.contains("not available"), "{}", finished.json);
        assert_eq!(events.last().unwrap().kind, AssistantEventKind::Error);
    }

    #[test]
    fn models_and_prompts() {
        let models = api::recommended_models();
        assert!(!models.is_empty());
        assert!(models.iter().all(|m| m.url.starts_with("https://")));
        let prompts = api::assistant_example_prompts().unwrap();
        assert!(prompts.iter().any(|p| p.language == "de"));
        assert!(prompts.iter().any(|p| p.language == "en"));
    }
}

//! The assistant of the web demo: a chat model that runs in the browser, and the calls from Rust
//! that wait for a reply of the app.
//!
//! This module is a `rust_input` of `flutter_rust_bridge` (see `app/flutter_rust_bridge.yaml`);
//! the generated Dart code lives in `app/lib/src/rust/dart_calls.dart`.
//!
//! Elsewhere Rust calls Dart through `DartFnFuture`. In the web build that does not work
//! (`flutter_rust_bridge` 2.13.0): the callback and its arguments arrive as JavaScript numbers,
//! which Dart compiled to WebAssembly reads as `double`, never as the `int` that the generated
//! code expects. Streams and replies are serialized and do not have the problem. So a call goes
//! out as an event of [`dart_calls_listen`], and Dart answers it with [`dart_calls_reply_chat`]
//! or [`dart_calls_reply_action`]; the worker thread of the running message waits meanwhile.

use std::collections::HashMap;
use std::sync::mpsc::{channel, Sender};
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};

use crate::api::AssistantSession;
use crate::app_actions::{AppActionDto, AppActionReplyDto};

/// One message of a [`ChatPromptDto`].
#[derive(Debug, Clone, PartialEq)]
pub struct ChatPromptMessageDto {
    /// `"system"`, `"user"` or `"assistant"`; the system message comes first, then the other two
    /// alternate, the last one is a user message.
    pub role: String,
    /// Message text.
    pub content: String,
}

/// One generation request of the chat model of [`assistant_create_chat`].
#[derive(Debug, Clone, PartialEq)]
pub struct ChatPromptDto {
    /// The conversation, with the reply format and the tool list in the system message.
    pub messages: Vec<ChatPromptMessageDto>,
    /// GBNF grammar (root rule `root`) of the reply; the model must not write anything else.
    pub grammar: String,
    /// Upper bound on generated tokens.
    pub max_tokens: u32,
    /// Sampling temperature, dimensionless, 0..=2; 0 = always the likeliest token.
    pub temperature: f32,
}

/// The chat model's reply to a [`ChatPromptDto`].
#[derive(Debug, Clone, PartialEq)]
pub struct ChatReplyDto {
    /// Generated text (ignored when `error` is set or `cancelled`).
    pub text: String,
    /// User-facing error message; `None` on success.
    pub error: Option<String>,
    /// `true` if the generation was stopped by the user.
    pub cancelled: bool,
}

/// One call that waits for a reply under its `id`: either the `prompt` or the `action` is given.
#[derive(Debug, Clone, PartialEq)]
pub struct DartCallDto {
    pub id: u32,
    /// For the chat model; answered with [`dart_calls_reply_chat`].
    pub prompt: Option<ChatPromptDto>,
    /// For the app; answered with [`dart_calls_reply_action`].
    pub action: Option<AppActionDto>,
}

enum Reply {
    Chat(ChatReplyDto),
    Action(AppActionReplyDto),
}

/// Hands a call to Dart; `false` if nobody listens any more.
type Listener = Arc<dyn Fn(DartCallDto) -> bool + Send + Sync>;

struct Calls {
    listener: Mutex<Option<Listener>>,
    /// The id of the last call, and the calls without a reply.
    waiting: Mutex<(u32, HashMap<u32, Sender<Reply>>)>,
}

fn lock<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(PoisonError::into_inner)
}

impl Calls {
    /// Blocks until Dart has replied; `None` if nobody listens or the calls were closed.
    fn call(&self, prompt: Option<ChatPromptDto>, action: Option<AppActionDto>) -> Option<Reply> {
        let (sender, reply) = channel();
        let id = {
            let mut w = lock(&self.waiting);
            w.0 = w.0.wrapping_add(1);
            let id = w.0;
            w.1.insert(id, sender);
            id
        };
        // Not called under the lock: `dart_calls_close` takes it on the browser's main thread,
        // which must not wait.
        let listener = lock(&self.listener).clone();
        let sent = listener.is_some_and(|l| l(DartCallDto { id, prompt, action }));
        if !sent {
            lock(&self.waiting).1.remove(&id);
            return None;
        }
        reply.recv().ok()
    }

    fn reply(&self, id: u32, reply: Reply) {
        let sender = lock(&self.waiting).1.remove(&id);
        if let Some(s) = sender {
            // The caller only stops waiting when the calls are closed.
            let _ = s.send(reply);
        }
    }

    fn chat(&self, prompt: ChatPromptDto) -> ChatReplyDto {
        match self.call(Some(prompt), None) {
            Some(Reply::Chat(r)) => r,
            // The session was closed while it wrote.
            _ => ChatReplyDto {
                text: String::new(),
                error: None,
                cancelled: true,
            },
        }
    }

    fn action(&self, action: AppActionDto) -> AppActionReplyDto {
        match self.call(None, Some(action)) {
            Some(Reply::Action(r)) => r,
            _ => AppActionReplyDto {
                result_json: String::new(),
                error: Some("the app has closed the session".to_string()),
                project_json: None,
            },
        }
    }
}

/// The calls of one session.
#[flutter_rust_bridge::frb(opaque)]
pub struct DartCalls {
    inner: Arc<Calls>,
}

/// Calls without a listener; see [`dart_calls_listen`].
#[flutter_rust_bridge::frb(sync)]
pub fn dart_calls_new() -> DartCalls {
    DartCalls {
        inner: Arc::new(Calls {
            listener: Mutex::new(None),
            waiting: Mutex::new((0, HashMap::new())),
        }),
    }
}

/// The calls, as they come. Listen before the session gets its first message: a call without a
/// listener fails. Every call has to be answered, or [`dart_calls_close`] has to end them.
#[flutter_rust_bridge::frb(sync)]
pub fn dart_calls_listen(calls: &DartCalls, sink: crate::frb_generated::StreamSink<DartCallDto>) {
    *lock(&calls.inner.listener) = Some(Arc::new(move |c| sink.add(c).is_ok()));
}

/// Answers the call `id` that had a prompt; does nothing if it does not wait any more.
#[flutter_rust_bridge::frb(sync)]
pub fn dart_calls_reply_chat(calls: &DartCalls, id: u32, reply: ChatReplyDto) {
    calls.inner.reply(id, Reply::Chat(reply));
}

/// Answers the call `id` that had an action; does nothing if it does not wait any more.
#[flutter_rust_bridge::frb(sync)]
pub fn dart_calls_reply_action(calls: &DartCalls, id: u32, reply: AppActionReplyDto) {
    calls.inner.reply(id, Reply::Action(reply));
}

/// Ends the calls that wait (a chat as cancelled, an action with an error) and the stream.
#[flutter_rust_bridge::frb(sync)]
pub fn dart_calls_close(calls: &DartCalls) {
    *lock(&calls.inner.listener) = None;
    lock(&calls.inner.waiting).1.clear();
}

/// Creates an assistant session on a chat model that runs on this device outside Rust and can be
/// held to a grammar: the model in the browser of the web demo (WebLLM). The model and the app,
/// which the assistant can operate, are reached through `calls`; the conversation loop, the
/// tools and the number guard stay in Rust. The session counts as local. `model_name` is shown
/// as `"local: <model_name>"`. `token_limit` is the part of the model's window, in tokens, that
/// prompt and reply together may use; a small one gets fewer tools. Errors: unknown language.
pub fn assistant_create_chat(
    language: String,
    model_name: String,
    token_limit: u32,
    calls: &DartCalls,
) -> Result<AssistantSession, String> {
    let (chat, app) = (calls.inner.clone(), calls.inner.clone());
    let generate = Box::new(move |p| chat.chat(p));
    let session = crate::assistant::create_chat(&language, &model_name, token_limit, generate)?;
    session.set_app_host(crate::app_actions::app_host(Box::new(move |a| {
        app.action(a)
    })));
    Ok(AssistantSession { inner: session })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::api::{AssistantEventDto, AssistantEventKind};
    use crate::app_actions::AppActionKindDto;

    /// Dart's side: a thread that answers every call with `answer`.
    fn listen(
        calls: &DartCalls,
        answer: impl Fn(&DartCalls, DartCallDto) + Send + 'static,
    ) -> std::thread::JoinHandle<()> {
        let (tx, rx) = channel();
        *lock(&calls.inner.listener) = Some(Arc::new(move |c| tx.send(c).is_ok()));
        let calls = DartCalls {
            inner: calls.inner.clone(),
        };
        std::thread::spawn(move || rx.into_iter().for_each(|c| answer(&calls, c)))
    }

    fn text(text: &str) -> ChatReplyDto {
        ChatReplyDto {
            text: text.into(),
            error: None,
            cancelled: false,
        }
    }

    fn send(s: &AssistantSession, message: &str) -> Vec<AssistantEventDto> {
        let mut events = Vec::new();
        s.inner.send(message, &mut |e| {
            events.push(e);
            true
        });
        events
    }

    #[test]
    fn the_model_and_the_app_answer_through_the_calls() {
        let calls = dart_calls_new();
        let dart = listen(&calls, |calls, c| match (c.prompt, c.action) {
            (Some(p), None) if p.messages.len() == 2 => dart_calls_reply_chat(
                calls,
                c.id,
                text("{\"tool\": \"app_new_project\", \"arguments\": {\"template\": \"buck\"}}"),
            ),
            (Some(_), None) => {
                dart_calls_reply_chat(calls, c.id, text("{\"answer\": \"It is open.\"}"));
            }
            (None, Some(a)) => {
                assert_eq!(a.kind, AppActionKindDto::NewProject);
                let reply = AppActionReplyDto {
                    result_json: "{\"status\": \"opened\"}".into(),
                    error: None,
                    project_json: None,
                };
                dart_calls_reply_action(calls, c.id, reply);
            }
            other => panic!("{other:?}"),
        });
        let s = assistant_create_chat("en".into(), "m".into(), 6_000, &calls).unwrap();
        let events = send(&s, "New buck converter");
        let tool = events
            .iter()
            .find(|e| e.kind == AssistantEventKind::ToolCallFinished)
            .unwrap();
        assert!(!tool.tool_error && tool.json.contains("opened"), "{tool:?}");
        assert_eq!(events.last().unwrap().text, "It is open.");
        assert!(lock(&calls.inner.waiting).1.is_empty());
        dart_calls_close(&calls);
        dart.join().unwrap();
    }

    #[test]
    fn closing_ends_a_call_that_waits() {
        let calls = dart_calls_new();
        let dart = listen(&calls, |calls, _| dart_calls_close(calls));
        let s = assistant_create_chat("en".into(), "m".into(), 6_000, &calls).unwrap();
        let last = send(&s, "Hi").pop().unwrap();
        assert_eq!(last.kind, AssistantEventKind::Cancelled);
        dart.join().unwrap();
        // Nobody listens any more: the next message does not wait either.
        assert_eq!(
            send(&s, "Hi").pop().unwrap().kind,
            AssistantEventKind::Cancelled
        );
        // A reply that comes too late is ignored.
        dart_calls_reply_chat(&calls, 1, text(""));
        assert!(assistant_create_chat("xx".into(), "m".into(), 6_000, &calls).is_err());
    }
}

// Worker of the assistant's language model in the web demo: WebLLM runs here, so that the page
// stays responsive while the model is loaded and writes. Started by assistant.js.
import { WebWorkerMLCEngineHandler } from './web-llm.js';

const handler = new WebWorkerMLCEngineHandler();
self.onmessage = (event) => handler.onmessage(event);

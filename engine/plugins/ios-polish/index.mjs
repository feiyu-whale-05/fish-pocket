// 润色 in the composer: rewrite the draft the user is about to send, without sending it and
// without touching the conversation. The model call happens here, through the same `ctx.llm`
// the session-title providers use, so the app needs no key of its own and the call is recorded
// nowhere.
//
//   POST /api/ios-polish  { text, provider, model, reasoningEffort? } → { text }
//
// The app passes the route: the global default model, or the one chosen in 设置 → 润色模型.
import { BlockAssembler, createUserMessage } from '@deepseek-ai/dsh-llm';

export const ROUTE = '/api/ios-polish';
/** The longest draft worth rewriting. Longer ones are refused, not truncated. */
export const MAX_INPUT = 8000;
const MAX_OUTPUT_TOKENS = 1600;
const TIMEOUT_MS = 60_000;

export const SYSTEM = 'Rewrite the message the user is about to send so that it reads clearly and '
  + 'says exactly what they meant. Keep their language, their voice, and every fact, name, number, '
  + 'link, path, code block and formatting mark. Do not add requirements, opinions or pleasantries '
  + 'they did not write, and do not answer the message: only rewrite it. Reply with the rewritten '
  + 'message alone, with no preamble, quotes or explanation.';

const json = (value, status = 200) =>
  new Response(JSON.stringify(value), { status, headers: { 'content-type': 'application/json' } });

export default class IosPolish {
  static inject = ['connection', 'llm'];

  constructor(ctx) {
    ctx.effect(() => ctx.connection.fetch.register({
      path: ROUTE,
      methods: ['POST'],
      requestBody: 'buffered',
      fetch: async (request) => {
        let body;
        try { body = await request.json(); } catch { body = undefined; }
        const text = typeof body?.text === 'string' ? body.text.trim() : '';
        const provider = typeof body?.provider === 'string' ? body.provider : '';
        const model = typeof body?.model === 'string' ? body.model : '';
        const effort = typeof body?.reasoningEffort === 'string' ? body.reasoningEffort : undefined;
        if (text === '') return json({ error: { kind: 'invalid', message: 'there is nothing to rewrite' } }, 400);
        if (text.length > MAX_INPUT) return json({ error: { kind: 'too-long', message: `that draft is longer than ${MAX_INPUT} characters` } }, 413);
        if (provider === '' || model === '') return json({ error: { kind: 'invalid', message: 'no model was given' } }, 400);
        const signal = AbortSignal.timeout(TIMEOUT_MS);
        try {
          return json({ text: await rewrite(ctx, { text, provider, model, effort, signal }) });
        } catch (error) {
          return json({ error: { kind: 'failed', message: error instanceof Error ? error.message : String(error) } }, 502);
        }
      },
    }), 'ios-polish: route');
  }
}

async function rewrite(ctx, { text, provider, model, effort, signal }) {
  const call = await ctx.llm.prepareCall({ provider, model, maxTokens: MAX_OUTPUT_TOKENS }, signal, (controls) => (
    effort === undefined ? controls : { ...controls, reasoningEffort: effort }
  ));
  const messages = [createUserMessage({ content: [{ type: 'text', text }], source: { kind: 'ios-polish' } })];
  const assembler = new BlockAssembler();
  for await (const chunk of call.stream({ ...call.config, messages, system: SYSTEM, purpose: 'ios-polish', signal })) {
    assembler.push(chunk);
  }
  const out = assembler.blocks().filter((block) => block.type === 'text').map((block) => block.text ?? '').join('').trim();
  if (out === '') throw new Error('the model returned nothing');
  return out;
}

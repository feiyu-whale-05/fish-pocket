// The mainland edition's own-key lines (plugins/fish-pocket/own-keys.mjs): a signed-in account
// first, then the service's review of what the user sent and of the answer; the Fish Pocket route
// and DeepSeek's own sign-in untouched.
import test from 'node:test';
import assert from 'node:assert/strict';
import { InputNotes, roundInput } from '../plugins/fish-pocket/input-marks.mjs';
import { MODERATED_ID_PREFIX, REAL_NAME_CODE, UNAVAILABLE_CODE, fingerprintOf, imageRoute, ownKeyGuard } from '../plugins/fish-pocket/own-keys.mjs';

const text = (value) => ({ type: 'text', text: value });
const user = (id, content, rpcId = `fp:session:typed::${id}`) => ({ id, role: 'user', content, source: { kind: 'user', rpcId } });
const assistant = (content) => ({ role: 'assistant', content });

/** A provider's answer: the given texts, one delta each, in one text block. */
async function* answer(texts, { tail = [] } = {}) {
  yield { type: 'block-start', index: 0, blockType: 'text' };
  for (const piece of texts) {
    await new Promise((resolve) => setImmediate(resolve));
    yield { type: 'text-delta', index: 0, text: piece };
  }
  yield { type: 'block-end', index: 0, block: { type: 'text', text: texts.join('') } };
  yield* tail;
  yield { type: 'finish', reason: { kind: 'stop' } };
}

/** The guard with a stand-in service: `reply(path, body)` answers each request ({status, json}). */
function setup({ key = 'fpk_test', reply, kept } = {}) {
  const calls = [];
  const fetchImpl = async (url, init) => {
    const body = JSON.parse(init.body);
    const path = new URL(url).pathname;
    calls.push({ path, body, auth: init.headers.authorization, bundle: init.headers['x-client-bundle'] });
    const answered = await reply(path, body);
    if (answered instanceof Error) throw answered;
    return new Response(JSON.stringify(answered.json ?? {}), { status: answered.status ?? 200 });
  };
  const notes = new InputNotes();
  const guard = ownKeyGuard({
    origin: 'https://fish.test',
    bundle: 'com.wsw.dsh-ios',
    notes,
    keyOf: async () => key,
    imageSettings: () => ({ provider: 'seedream' }),
    keptFile: kept,
    fetchImpl,
  });
  return { guard, calls, notes };
}

const pass = (extra = {}) => ({ status: 200, json: { id: 'r-1', verdict: 'pass', reply: 'block', images: 'block', ...extra } });
const collect = async (stream) => {
  const chunks = [];
  for await (const chunk of stream) chunks.push(chunk);
  return chunks;
};
const said = (chunks) => chunks.filter((chunk) => chunk.type === 'text-delta').map((chunk) => chunk.text).join('');

test('leaves the Fish Pocket route and DeepSeek\'s own sign-in alone', async () => {
  const { guard, calls } = setup({ reply: () => pass() });
  for (const provider of ['fish-pocket', 'deepseek-account']) {
    const chunks = await collect(guard.stream({ provider, model: 'm', messages: [user('u1', [text('hi')])] }, () => answer(['Hi'])));
    assert.equal(said(chunks), 'Hi');
  }
  assert.deepEqual(calls, []);
});

test('holds the round back without a key, without the account and without a number', async () => {
  const expectRealName = (chunks, reason) => {
    assert.equal(chunks.length, 1);
    const { failure } = chunks[0].reason;
    assert.equal(chunks[0].reason.kind, 'error');
    assert.equal(failure.code, REAL_NAME_CODE);
    assert.match(failure.message, /Fish Pocket/);
    assert.match(failure.message, /real_name_required/);
    assert.match(failure.message, new RegExp(reason));
  };
  let sent = 0;
  const provider = () => { sent += 1; return answer(['Hi']); };
  const options = { provider: 'deepseek-official', model: 'deepseek-chat', messages: [user('u1', [text('hi')])] };

  expectRealName(await collect(setup({ key: '', reply: () => pass() }).guard.stream(options, provider)), 'signed_out');
  expectRealName(await collect(setup({ reply: () => ({ status: 401, json: { error: { code: 'invalid_api_key' } } }) }).guard.stream(options, provider)), 'signed_out');
  expectRealName(await collect(setup({ reply: () => ({ status: 451, json: { error: { code: 'phone_required' } } }) }).guard.stream(options, provider)), 'phone_required');
  assert.equal(sent, 0);
});

test('sends the user\'s own words of the round for review, then the request', async () => {
  const { guard, calls, notes } = setup({ reply: () => pass({ reply: 'off' }) });
  const prompt = user('u2', [text('帮我写首诗')], 'fp:bot:voice::u2');
  notes.note(prompt);
  const messages = [
    user('u1', [text('早')]),
    assistant([text('早上好')]),
    { id: 't', role: 'user', content: [text('Time sampled while preparing turn 2')], source: { kind: 'context' } },
    prompt,
  ];
  const chunks = await collect(guard.stream({ provider: 'pi-ai:moonshot', model: 'kimi-k2', messages }, () => answer(['好的'])));
  assert.equal(said(chunks), '好的');
  assert.deepEqual(calls.map((call) => call.path), ['/v1/review']);
  assert.deepEqual(calls[0].body, {
    route: 'pi-ai:moonshot',
    model: 'kimi-k2',
    chat: 'bot',
    texts: [{ text: '帮我写首诗', form: 'voice' }],
    images: [],
    files: [],
  });
  assert.equal(calls[0].auth, 'Bearer fpk_test');
  assert.equal(calls[0].bundle, 'com.wsw.dsh-ios');
});

test('a copy of an admitted request sent through again is not reviewed again; the same round sent later is', async () => {
  const { guard, calls } = setup({ reply: () => pass() });
  const messages = [user('u1', [text('早')]), { id: 'a1', ...assistant([text('早上好')]) }, user('u2', [text('讲个笑话')])];
  const options = Object.freeze({ provider: 'deepseek-official', model: 'deepseek-chat', sessionId: 's1', messages });
  let sent = 0;
  // As DS Bot does: from inside the chain, a rewritten copy goes through \`llm/stream\` again.
  const reenter = () => guard.stream(Object.freeze({ ...options, sessionId: 'h:session:1' }), () => {
    sent += 1;
    return answer(['好的。'], { tail: [] });
  });
  assert.equal(said(await collect(guard.stream(options, reenter))), '好的。');
  assert.equal(sent, 1);
  assert.deepEqual(calls.map((call) => call.path), ['/v1/review', '/v1/review/reply']);
  // A retry once the first is over is a new request: reviewed again.
  await collect(guard.stream(options, () => answer(['好的。'])));
  assert.deepEqual(calls.map((call) => call.path), ['/v1/review', '/v1/review/reply', '/v1/review', '/v1/review/reply']);
  // Another request while one streams (another session, a title) is reviewed as usual.
  const other = { provider: 'deepseek-official', model: 'deepseek-chat', messages: [user('u9', [text('起个标题')])] };
  const nested = () => (async function* () {
    yield* await collect(guard.stream(other, () => answer(['标题'])));
    yield* answer(['好的。']);
  })();
  await collect(guard.stream(options, nested));
  assert.equal(calls.filter((call) => call.path === '/v1/review').length, 4);
  assert.equal(fingerprintOf({ ...options, messages: [{ role: 'user', content: [text('x')] }] }), undefined);
});

test('answers a refused round with the service\'s refusal, which the app hides', async () => {
  const { guard } = setup({ reply: () => ({ status: 200, json: { id: 'r-9', verdict: 'refused', refusal: '抱歉，不符合规则。' } }) });
  let sent = false;
  const chunks = await collect(guard.stream({ provider: 'deepseek-official', model: 'm', messages: [user('u1', [text('bad')])] }, () => {
    sent = true;
    return answer(['no']);
  }));
  assert.equal(sent, false);
  assert.equal(said(chunks), '抱歉，不符合规则。');
  const finish = chunks.at(-1);
  assert.deepEqual(finish.reason, { kind: 'stop' });
  assert.equal(finish.replayState.response.responseId, `${MODERATED_ID_PREFIX}r-9`);
});

test('asks again only when the user sent something, or after the account was last confirmed long ago', async () => {
  const { guard, calls } = setup({ reply: () => pass({ reply: 'off' }) });
  const first = [user('u1', [text('查一下天气')])];
  await collect(guard.stream({ provider: 'deepseek-official', model: 'm', messages: first }, () => answer(['好'])));
  // The agent goes on after a tool result: nothing new from the user.
  const after = [...first, assistant([{ type: 'tool-call', id: 'c1', name: 'web', arguments: '{}' }]), { role: 'tool', toolCallId: 'c1', content: [text('晴')] }];
  await collect(guard.stream({ provider: 'deepseek-official', model: 'm', messages: after }, () => answer(['晴天'])));
  assert.equal(calls.length, 1);
  await collect(guard.stream({ provider: 'deepseek-official', model: 'm', messages: [...after, assistant([text('晴天')]), user('u2', [text('谢谢')])] }, () => answer(['不客气'])));
  assert.equal(calls.length, 2);
});

test('when the review cannot be reached: a key it accepted before goes through, a new one waits', async (t) => {
  const dir = await import('node:fs/promises').then((fs) => fs.mkdtemp('/tmp/own-keys-'));
  t.after(() => import('node:fs/promises').then((fs) => fs.rm(dir, { recursive: true, force: true })));
  const kept = `${dir}/own-key-review.json`;
  const options = { provider: 'deepseek-official', model: 'm', messages: [user('u1', [text('hi')])] };

  const unreachable = setup({ kept, reply: () => new Error('offline') });
  const waiting = await collect(unreachable.guard.stream(options, () => answer(['Hi'])));
  assert.equal(waiting[0].reason.failure.code, UNAVAILABLE_CODE);

  await collect(setup({ kept, reply: () => pass({ reply: 'off' }) }).guard.stream(options, () => answer(['Hi'])));
  // After a restart, still offline: the key was accepted before.
  const later = setup({ kept, reply: () => ({ status: 502, json: {} }) });
  assert.equal(said(await collect(later.guard.stream(options, () => answer(['Hi'])))), 'Hi');
});

test('sends the answer for review in pieces and stops it when the service says so', async () => {
  const pieces = [];
  const { guard } = setup({
    reply: (path, body) => {
      if (path === '/v1/review') return pass();
      pieces.push(body);
      return { status: 200, json: body.text.includes('BAD') ? { stop: true, stopped: '（已中止）' } : { stop: false } };
    },
  });
  let closed = false;
  async function* provider() {
    try {
      yield* answer([`${'好'.repeat(520)}。`, 'BAD 的内容。', ...Array.from({ length: 300 }, () => '后面还有很多字')]);
    } finally {
      closed = true;
    }
  }
  const chunks = await collect(guard.stream({ provider: 'deepseek-official', model: 'm', messages: [user('u1', [text('写长文')])] }, provider));
  assert.equal(closed, true);
  assert.ok(pieces[0].text.startsWith('好'), 'the first piece goes at the end of a sentence past 500 characters');
  assert.equal(pieces[0].id, 'r-1');
  const out = said(chunks);
  assert.ok(out.endsWith('（已中止）'), out.slice(-20));
  assert.ok(!out.includes('后面还有很多字'.repeat(300)));
  const end = chunks.findLast((chunk) => chunk.type === 'block-end');
  assert.ok(end.block.text.endsWith('（已中止）'));
  assert.deepEqual(chunks.at(-1), { type: 'finish', reason: { kind: 'stop' } });
});

test('a short answer goes for review whole when it ends; a tool call cut off is not run', async () => {
  const pieces = [];
  const { guard } = setup({
    reply: (path, body) => {
      if (path === '/v1/review') return pass();
      pieces.push(body);
      return { status: 200, json: { stop: false } };
    },
  });
  await collect(guard.stream({ provider: 'deepseek-official', model: 'm', messages: [user('u1', [text('hi')])] }, () => answer(['Hello', ' there'])));
  assert.deepEqual(pieces.map(({ text, finished }) => ({ text, finished })), [{ text: 'Hello there', finished: true }]);

  // Stopped while a tool call is being written.
  const stopping = setup({ reply: (path) => (path === '/v1/review' ? pass() : { status: 200, json: { stop: true } }) });
  async function* calling() {
    yield { type: 'block-start', index: 0, blockType: 'text' };
    yield { type: 'text-delta', index: 0, text: 'x'.repeat(1_200) };
    yield { type: 'block-end', index: 0, block: { type: 'text', text: 'x'.repeat(1_200) } };
    yield { type: 'block-start', index: 1, blockType: 'tool-call' };
    for (;;) {
      await new Promise((resolve) => setTimeout(resolve, 5));
      yield { type: 'tool-call-delta', index: 1, id: 'c1', name: 'bash', argumentsDelta: '{' };
    }
  }
  const chunks = await collect(stopping.guard.stream({ provider: 'deepseek-official', model: 'm', messages: [user('u1', [text('hi')])] }, calling));
  const closing = chunks.find((chunk) => chunk.type === 'block-end' && chunk.index === 1);
  assert.equal(closing.block.type, 'text');
  assert.match(closing.block.text, /已中止/);
});

test('image tools: the Fish Pocket channel goes as it is, other services are reviewed first', async () => {
  const { guard, calls } = setup({ reply: (path, body) => (body.texts[0]?.text.includes('BAD') ? { status: 200, json: { verdict: 'refused', refusal: '不行' } } : pass()) });
  let ran = 0;
  const run = async () => { ran += 1; return { content: [text('done')] }; };

  await guard.tool({ name: 'generate_image', arguments: { prompt: '一只猫', provider: 'openai-compat', channel: 'fishpocket' } }, run);
  assert.equal(calls.length, 0);
  await guard.tool({ name: 'edit_image', arguments: { prompt: '换成蓝色', model: 'seedream-4' } }, run);
  assert.deepEqual(calls[0].body, { action: 'image.edit', route: 'seedream', model: 'seedream-4', texts: [{ text: '换成蓝色', form: 'unknown' }], images: [], files: [] });
  const refused = await guard.tool({ name: 'generate_images', arguments: { prompts: ['BAD'] } }, run);
  assert.equal(refused.isError, true);
  assert.equal(refused.content[0].text, '不行');
  await guard.tool({ name: 'bash', arguments: {} }, run);
  assert.equal(ran, 3);
});

test('imageRoute follows the call, then the settings, then dsh-image-gen\'s own default', () => {
  assert.deepEqual(imageRoute({}, undefined), { provider: 'google' });
  assert.deepEqual(imageRoute({}, { provider: 'seedream' }), { provider: 'seedream' });
  const channels = { provider: 'openai-compat', openaiCompatChannels: [{ id: 'relay' }, { id: 'fishpocket' }] };
  assert.deepEqual(imageRoute({}, channels), { provider: 'openai-compat', channel: 'relay' });
  assert.deepEqual(imageRoute({}, { ...channels, openaiCompatActiveChannel: 'fishpocket' }), { provider: 'openai-compat', channel: 'fishpocket' });
  assert.deepEqual(imageRoute({ channel: 'relay' }, { ...channels, openaiCompatActiveChannel: 'fishpocket' }), { provider: 'openai-compat', channel: 'relay' });
});

test('roundInput: what the user sent in the newest round, nothing of the engine\'s', () => {
  const notes = new InputNotes();
  const noted = user('u2', [text('看看这个'), { type: 'image', attachment: { attachmentId: 'sha256:aa', width: 10, height: 10 } }, { type: 'file', attachment: { attachmentId: 'sha256:bbbbbbbbbb', name: 'a.txt', bytes: 12 } }], 'fp:session:typed:camera,file:u2');
  notes.note(noted);
  const input = roundInput([
    user('u1', [text('旧消息')]),
    assistant([text('好')]),
    { id: 'c', role: 'user', content: [text('<system-reminder>context</system-reminder>')], source: { kind: 'context' } },
    noted,
    // Noted before a restart: sent whole.
    user('u3', [text('重启前的')], 'other-id'),
  ], notes);
  assert.equal(input.chat, 'session');
  assert.deepEqual(input.texts, [{ text: '看看这个', form: 'typed' }, { text: '重启前的', form: 'unmarked' }]);
  assert.deepEqual(input.images.map((entry) => entry.form), ['camera']);
  assert.deepEqual(input.files, [{ name: 'a.txt', bytes: 12 }]);
});

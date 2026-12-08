// The mainland edition's own-key lines: real-name first, then the service's
// content review.
//
// In the mainland edition (FISH_POCKET_EDITION=cn) the model services the user
// set up with their own key or address are held to the same rules as the
// Fish Pocket route: an account signed in with a bound phone number, what the
// user sends reviewed and recorded, the model's answers reviewed. Those
// requests go from here straight to the provider, so before each one the
// user's own content of the round (roundInput) goes to the service's review
// endpoint, and the request only goes on when it passes. Every model call
// passes `llm/stream`, whatever starts it (a session, a Bot, a group member, a
// subagent, a schedule, a call, a title); image tools pass `tools/execute`.
//
// - Not covered: the `fish-pocket` route (the service reviews it itself) and
//   `deepseek-account` (DeepSeek's own sign-in, which DeepSeek answers for);
//   an image tool call that uses the Fish Pocket channel.
// - No key, or the service says the key is gone (401) or the account has no
//   number (451): the round is not sent; it ends with REAL_NAME_CODE, which
//   the app shows as a card to sign in, bind a number, or switch to DeepSeek's
//   own sign-in. Configured keys stay as they are.
// - A key the service accepted is trusted for CONFIRMED_MS: requests with
//   nothing new from the user in that time (the agent going on after tool
//   results) do not ask again. When the service cannot be reached, a key it
//   ever accepted goes through unreviewed; one it never did fails, to retry.
// - Refused: the provider gets nothing; the answer is the service's refusal,
//   with an id the app hides like the Fish Pocket route's (`fp-moderated-`).
// - The answer streams through as it comes; pieces of it go for review the way
//   the service cuts the Fish Pocket route's (about SEGMENT characters, at the
//   end of a sentence, OVERLAP repeated, at most MAX_REVIEWS). When the service
//   says stop, the provider's stream is closed and the answer ends with the
//   service's words.
// - DS Bot sends some requests through `llm/stream` again from inside the
//   chain, as a rewritten copy (its cache key, tool scoping, pictures,
//   secrets): a copy of a request that was admitted and is still streaming
//   goes straight through, so each request is reviewed and recorded once.
import { createHash, randomUUID } from 'node:crypto';
import fs from 'node:fs';
import { requestImageDimensions } from '@deepseek-ai/dsh-attachment';
import { roundInput } from './input-marks.mjs';

/** Routes that are not the user's own key: the service's own, and DeepSeek's sign-in. */
export const EXEMPT_ROUTES = new Set(['fish-pocket', 'deepseek-account']);
/** The failure code of a round held back for want of a signed-in account with a number. */
export const REAL_NAME_CODE = 'REAL_NAME_REQUIRED';
/** The failure code of a round held back because the review could not be reached. */
export const UNAVAILABLE_CODE = 'REVIEW_UNAVAILABLE';
export const IMAGE_TOOLS = new Set(['generate_image', 'generate_images', 'edit_image']);
/** The Fish Pocket image channel the app sets up in dsh-image-gen (FishPocketImageGen.swift). */
export const FISH_POCKET_CHANNEL = 'fishpocket';
/** How a refused round's answer id starts (the service's MODERATED_ID_PREFIX). */
export const MODERATED_ID_PREFIX = 'fp-moderated-';

export const CONFIRMED_MS = 10 * 60 * 1000;
const REVIEW_TIMEOUT_MS = 10_000;
const REPLY_TIMEOUT_MS = 15_000;
export const SEGMENT = 500;
const FORCED = 1_000;
const OVERLAP = 50;
const MAX_REVIEWS = 20;
const MAX_REASONING = 8_000;
const SENTENCE_END = /[。！？!?\n]/;
const MAX_PICTURES = 16;
const PICTURE_TARGET = { maxPixels: 1_048_576, maxBytes: 1_048_576 };
/** How many accepted keys are kept (by hash) across restarts. */
const KEPT_KEYS = 8;

const REFUSAL = '抱歉，这条消息不符合内容安全规则，无法处理。(Sorry, this message violates the content rules and can\'t be processed.)';
const STOPPED = '\n\n（这条回复不符合内容安全规则，已中止。）(This reply was stopped: it violates the content rules.)';
const REAL_NAME_TEXT = '根据国家规定，使用生成式人工智能服务需要实名。登录 Fish Pocket 账号并绑定手机号后，就能继续使用自己配置的模型服务。(Generative AI services need real-name verification: sign in to Fish Pocket and bind a phone number to go on using your own model services.)';
const UNAVAILABLE_TEXT = '暂时无法确认 Fish Pocket 账号，请稍后再试。(Fish Pocket could not be reached to check the account. Try again later.)';

const hashOf = (key) => createHash('sha256').update(key).digest('hex');

/** A failure as dsh-llm records one, quoting the service the way the app reads it. */
function failure(code, status, reason, text) {
  return {
    message: `${status}: ${JSON.stringify({ error: { code: code === REAL_NAME_CODE ? 'real_name_required' : 'review_unavailable', reason, message: text } })} (Fish Pocket)`,
    code,
    status,
  };
}

const failed = (reason) => ({ type: 'finish', reason: { kind: 'error', failure: reason } });
const aborted = () => ({ type: 'finish', reason: { kind: 'aborted', failure: { message: 'aborted', code: 'ABORTED' } } });

/** The whole answer of a refused round. */
function* refusal(text, id) {
  yield { type: 'block-start', index: 0, blockType: 'text' };
  yield { type: 'text-delta', index: 0, text };
  yield { type: 'block-end', index: 0, block: { type: 'text', text } };
  yield {
    type: 'finish',
    reason: { kind: 'stop' },
    replayState: { response: { kind: 'fish-pocket-review', version: 1, responseId: `${MODERATED_ID_PREFIX}${id}` } },
  };
}

/**
 * What tells a request from another: its route, model, purpose and every
 * message's id, which a rewritten copy keeps. Undefined when a message has no
 * id: such a request is never taken for another.
 */
export function fingerprintOf(options) {
  const messages = options?.messages;
  if (!Array.isArray(messages) || messages.length === 0) return undefined;
  const hash = createHash('sha256').update(`${options.provider}\u0000${options.model}\u0000${options.purpose ?? ''}`);
  for (const message of messages) {
    if (typeof message?.id !== 'string' || message.id === '') return undefined;
    hash.update(`\u0000${message.id}`);
  }
  return hash.digest('hex');
}

/** Which image provider and channel a tool call uses: its own arguments, else dsh-image-gen's settings. */
export function imageRoute(args, settings) {
  const provider = (typeof args?.provider === 'string' && args.provider) || settings?.provider || 'google';
  if (provider !== 'openai-compat') return { provider };
  const channels = Array.isArray(settings?.openaiCompatChannels) ? settings.openaiCompatChannels : [];
  const channel = (typeof args?.channel === 'string' && args.channel.trim())
    || channels.find((entry) => entry?.id === settings?.openaiCompatActiveChannel?.trim())?.id
    || channels[0]?.id
    || 'default';
  return { provider, channel };
}

/**
 * The guard. `keyOf` reads the runtime key; `attachments` is dsh-attachment's
 * store (pictures); `imageSettings` reads dsh-image-gen's settings; `keptFile`
 * keeps the hashes of keys the service accepted.
 */
export function ownKeyGuard({ origin, bundle, keyOf, notes, attachments, imageSettings, keptFile, logger, fetchImpl = globalThis.fetch, now = Date.now }) {
  const base = `${String(origin).replace(/\/+$/, '')}/v1`;
  const confirmed = new Map();
  let kept = [];
  try {
    if (keptFile) kept = JSON.parse(fs.readFileSync(keptFile, 'utf8')).keys ?? [];
  } catch {
    // Nothing kept yet.
  }
  // What the service last said about its reviews: whether to send pictures and answers.
  let modes = { reply: 'block', images: 'block' };

  const keep = (hash) => {
    if (kept.includes(hash)) return;
    kept = [hash, ...kept].slice(0, KEPT_KEYS);
    if (!keptFile) return;
    try {
      fs.writeFileSync(`${keptFile}.tmp`, JSON.stringify({ keys: kept }));
      fs.renameSync(`${keptFile}.tmp`, keptFile);
    } catch (error) {
      logger?.warn(`fish-pocket: could not keep the review state (${error?.message ?? error})`);
    }
  };

  const post = async (path, key, body, signal, timeout) => {
    const response = await fetchImpl(`${base}${path}`, {
      method: 'POST',
      headers: { authorization: `Bearer ${key}`, 'content-type': 'application/json', accept: 'application/json', ...(bundle ? { 'x-client-bundle': bundle } : {}) },
      body: JSON.stringify(body),
      signal: signal ? AbortSignal.any([signal, AbortSignal.timeout(timeout)]) : AbortSignal.timeout(timeout),
    });
    let json;
    try {
      json = await response.json();
    } catch {
      json = undefined;
    }
    return { status: response.status, json };
  };

  /** The service's verdict on a round: {pass, id?, reply}, {refused, id, text}, or {fail}. */
  const admit = async (key, body, signal) => {
    const hash = hashOf(key);
    const fresh = (confirmed.get(hash) ?? 0) > now();
    const content = body.texts.length > 0 || body.images.length > 0 || body.files.length > 0;
    if (fresh && !content) return { pass: true, reply: modes.reply };
    let answer;
    try {
      answer = await post('/review', key, body, signal, REVIEW_TIMEOUT_MS);
    } catch (error) {
      if (signal?.aborted) return { aborted: true };
      answer = { error };
    }
    const { status, json } = answer;
    if (status === 200 && (json?.verdict === 'pass' || json?.verdict === 'refused')) {
      confirmed.set(hash, now() + CONFIRMED_MS);
      keep(hash);
      modes = { reply: json.reply ?? modes.reply, images: json.images ?? modes.images };
      if (json.verdict === 'refused') return { refused: true, id: json.id ?? randomUUID(), text: json.refusal ?? REFUSAL };
      return { pass: true, id: json.id, reply: modes.reply };
    }
    if (status === 401) {
      confirmed.delete(hash);
      return { fail: failure(REAL_NAME_CODE, 451, 'signed_out', REAL_NAME_TEXT) };
    }
    if (status === 451) {
      confirmed.delete(hash);
      return { fail: failure(REAL_NAME_CODE, 451, json?.error?.code ?? 'phone_required', REAL_NAME_TEXT) };
    }
    logger?.warn(`fish-pocket: the review could not be reached (${answer.error?.message ?? `HTTP ${status}`})`);
    // Reachable only for a key the service accepted before: unreviewed then, and its answer too.
    if (kept.includes(hash)) return { pass: true, reply: 'off' };
    return { fail: failure(UNAVAILABLE_CODE, 503, 'unreachable', UNAVAILABLE_TEXT) };
  };

  /** The round's pictures as data URLs, when the service reviews pictures. */
  const pictures = async (images, signal) => {
    if (modes.images === 'off' || !attachments) return [];
    const out = [];
    for (const { block, form } of images.slice(0, MAX_PICTURES)) {
      try {
        const ref = block.attachment;
        const target = { ...requestImageDimensions(ref.width, ref.height, PICTURE_TARGET.maxPixels), maxBytes: PICTURE_TARGET.maxBytes };
        const image = await attachments.readImageRequest(ref, target, signal);
        out.push({ url: `data:${image.mediaType};base64,${Buffer.from(image.data).toString('base64')}`, form, ...(ref.name ? { name: ref.name } : {}) });
      } catch (error) {
        if (signal?.aborted) throw error;
        logger?.warn(`fish-pocket: could not read a picture for review (${error?.message ?? error})`);
      }
    }
    return out;
  };

  /** The answer, passed through as it comes, its pieces reviewed; stopped when the service says so. */
  async function* reviewed(chunks, { key, id }) {
    const iterator = chunks[Symbol.asyncIterator]();
    let text = '';
    let reasoning = '';
    let reviewedTo = 0;
    let reviews = 0;
    let finished = false;
    let stopWith;
    let stop;
    const stopping = new Promise((resolve) => { stop = resolve; });
    const send = (end, last) => {
      if (reviews >= MAX_REVIEWS) return false;
      const from = Math.max(0, reviewedTo - OVERLAP);
      const piece = text.slice(from, end);
      reviewedTo = Math.max(reviewedTo, end);
      const thought = reasoning.slice(-MAX_REASONING);
      reasoning = '';
      if (piece.trim() === '' && thought.trim() === '') return true;
      reviews += 1;
      post('/review/reply', key, { id, text: piece, reasoning: thought, finished: last }, undefined, REPLY_TIMEOUT_MS).then(
        ({ json }) => {
          if (json?.stop === true && !finished) stop(typeof json.stopped === 'string' ? json.stopped : STOPPED);
        },
        (error) => logger?.warn(`fish-pocket: an answer review failed (${error?.message ?? error})`),
      );
      return true;
    };
    const pieceEnd = () => {
      const pending = text.length - reviewedTo;
      if (pending < SEGMENT) return null;
      const after = text.slice(reviewedTo + SEGMENT, reviewedTo + FORCED);
      const sentence = after.search(SENTENCE_END);
      if (sentence >= 0) return reviewedTo + SEGMENT + sentence + 1;
      return pending >= FORCED ? reviewedTo + FORCED : null;
    };

    const open = new Map();
    let last = -1;
    try {
      for (;;) {
        const next = iterator.next();
        const raced = await Promise.race([next, stopping.then((words) => ({ stopped: words }))]);
        if (raced.stopped !== undefined) {
          stopWith = raced.stopped;
          next.catch(() => undefined);
          break;
        }
        if (raced.done) break;
        const chunk = raced.value;
        if (chunk?.type === 'block-start') {
          open.set(chunk.index, { type: chunk.blockType, text: '' });
          last = Math.max(last, chunk.index);
        } else if (chunk?.type === 'block-end') {
          open.delete(chunk.index);
        } else if (chunk?.type === 'text-delta') {
          const block = open.get(chunk.index);
          if (block) block.text += chunk.text;
          text += chunk.text;
        } else if (chunk?.type === 'reasoning-delta') {
          const block = open.get(chunk.index);
          if (block) block.text += chunk.text;
          reasoning = (reasoning + chunk.text).slice(-MAX_REASONING * 2);
        } else if (chunk?.type === 'finish') {
          finished = true;
          send(text.length, true);
        }
        yield chunk;
        if (chunk?.type === 'text-delta') {
          for (let end = pieceEnd(); end !== null && send(end, false); end = pieceEnd());
        }
      }
      if (!finished && stopWith === undefined) send(text.length, true);
    } finally {
      if (stopWith !== undefined || !finished) await iterator.return?.().catch?.(() => undefined);
    }
    if (stopWith === undefined) return;
    // The provider's stream is closed: the open blocks end, the answer ends with the service's words.
    finished = true;
    let said = false;
    for (const [index, block] of open) {
      if (block.type === 'reasoning') {
        yield { type: 'block-end', index, block: { type: 'reasoning', text: block.text } };
      } else if (block.type === 'text' && !said) {
        yield { type: 'text-delta', index, text: stopWith };
        yield { type: 'block-end', index, block: { type: 'text', text: block.text + stopWith } };
        said = true;
      } else {
        // A tool call cut off mid-way is not run: it ends as text.
        yield { type: 'block-end', index, block: { type: 'text', text: block.type === 'text' ? block.text || '…' : said ? '…' : stopWith } };
        said = true;
      }
    }
    if (!said) {
      const index = last + 1;
      yield { type: 'block-start', index, blockType: 'text' };
      yield { type: 'text-delta', index, text: stopWith };
      yield { type: 'block-end', index, block: { type: 'text', text: stopWith } };
    }
    yield { type: 'finish', reason: { kind: 'stop' } };
  }

  // Requests admitted and still streaming, by fingerprint: their copies pass through.
  const streaming = new Map();
  const through = async function* (print, chunks) {
    if (print === undefined) return yield* chunks();
    streaming.set(print, (streaming.get(print) ?? 0) + 1);
    try {
      yield* chunks();
    } finally {
      const left = streaming.get(print) - 1;
      if (left > 0) streaming.set(print, left);
      else streaming.delete(print);
    }
  };

  /** `llm/stream`: every model call. */
  function stream(options, next) {
    if (EXEMPT_ROUTES.has(options?.provider)) return next();
    const print = fingerprintOf(options);
    if (print !== undefined && streaming.has(print)) return next();
    return guarded(options, next, print);
  }

  async function* guarded(options, next, print) {
    const signal = options.signal;
    const key = await keyOf();
    if (!key) {
      yield failed(failure(REAL_NAME_CODE, 451, 'signed_out', REAL_NAME_TEXT));
      return;
    }
    const input = roundInput(options.messages ?? [], notes);
    let images;
    try {
      images = await pictures(input.images, signal);
    } catch {
      yield aborted();
      return;
    }
    const verdict = await admit(key, {
      route: options.provider,
      model: options.model,
      ...(input.chat ? { chat: input.chat } : {}),
      texts: input.texts,
      images,
      files: input.files,
    }, signal);
    if (verdict.aborted) return yield aborted();
    if (verdict.fail) return yield failed(verdict.fail);
    if (verdict.refused) return yield* refusal(verdict.text, verdict.id);
    if (verdict.reply === 'off') return yield* through(print, next);
    yield* through(print, () => reviewed(next(), { key, id: verdict.id ?? randomUUID() }));
  }

  /** `tools/execute`: the image tools, unless they use the Fish Pocket channel. */
  async function tool(exec, next) {
    if (!IMAGE_TOOLS.has(exec?.name)) return next();
    let settings;
    try {
      settings = await imageSettings?.();
    } catch {
      settings = undefined;
    }
    const route = imageRoute(exec.arguments, settings);
    if (route.provider === 'openai-compat' && route.channel === FISH_POCKET_CHANNEL) return next();
    const refuse = (text, code) => ({
      content: [{ type: 'text', text }],
      isError: true,
      error: { message: text, info: { name: 'ImageReviewError', code } },
    });
    const key = await keyOf();
    if (!key) return refuse(REAL_NAME_TEXT, REAL_NAME_CODE);
    const args = exec.arguments ?? {};
    const prompts = [args.prompt, ...(Array.isArray(args.prompts) ? args.prompts : [])].filter((value) => typeof value === 'string' && value.trim() !== '');
    const verdict = await admit(key, {
      action: exec.name === 'edit_image' ? 'image.edit' : 'image.generate',
      route: route.channel ? `${route.provider}:${route.channel}` : route.provider,
      model: (typeof args.model === 'string' && args.model) || 'default',
      texts: prompts.map((text) => ({ text, form: 'unknown' })),
      images: [],
      files: [],
    }, exec.signal);
    if (verdict.aborted) return refuse('aborted', 'ABORTED');
    if (verdict.fail) return refuse(verdict.fail.code === REAL_NAME_CODE ? REAL_NAME_TEXT : UNAVAILABLE_TEXT, verdict.fail.code);
    if (verdict.refused) return refuse(verdict.text, 'CONTENT_REFUSED');
    return next();
  }

  return { stream, tool };
}

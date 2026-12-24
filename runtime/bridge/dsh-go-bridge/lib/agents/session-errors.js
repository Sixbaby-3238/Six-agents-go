// Shared session failure classifier for Six-agents-go anti-hijack guarantees.
// A transient conflict, unreachable driver, or even an explicit not-found error
// MUST NEVER trigger silent fresh-session replacement (`afresh`).

const BUSY_CODES = new Set([
  'session/writer-held',
  'writer-held',
  'thread-store-conflict',
  'busy_elsewhere',
  'EBUSY',
]);

const MISSING_CODES = new Set([
  'session/not-found',
  'session-not-found',
  'thread-not-found',
  'conversation-not-found',
  'not-found',
]);

const OFFLINE_CODES = new Set([
  'ECONNREFUSED',
  'ECONNRESET',
  'ETIMEDOUT',
  'EHOSTUNREACH',
  'ENETUNREACH',
  'EPIPE',
  'handshake-failed',
  'transport-disconnected',
  'backend-unavailable',
  'offline',
]);

const BUSY_MESSAGE = /session\/writer-held|writer[- ]held|thread-store conflict|already has an active writer|already owned by an active write handle|active writer/i;
const MISSING_MESSAGE = /\b(?:session|thread|conversation)\b[^.\n]{0,60}\b(?:not found|does not exist|deleted|no such)\b|unknown session/i;
const OFFLINE_MESSAGE = /ECONNREFUSED|ECONNRESET|ETIMEDOUT|handshake failed|socket|timed out|could not connect|daemon proxy connection failed|not running|exited \(code/i;
const CREDENTIAL_MESSAGE = /no API key for provider route|MISSING_CREDENTIAL|DEEPSEEK_API_KEY/i;

function collectChain(error) {
  const codes = [];
  const messages = [];
  const seen = new Set();
  let cur = error;
  while (cur && typeof cur === 'object' && !seen.has(cur)) {
    seen.add(cur);
    if (typeof cur.code === 'string' && cur.code) codes.push(cur.code);
    if (typeof cur.errorCode === 'string' && cur.errorCode) codes.push(cur.errorCode);
    if (typeof cur.message === 'string' && cur.message) messages.push(cur.message);
    cur = cur.cause;
  }
  if (typeof error === 'string' && error) messages.push(error);
  return { codes, message: messages.join(' | ') };
}

export function createBindingMismatchError(expectedHandle, actualHandle) {
  const err = new Error(
    `driver returned mismatched session handle: expected "${expectedHandle}", got "${actualHandle}"`,
  );
  err.code = 'binding_mismatch';
  err.expectedHandle = expectedHandle;
  err.actualHandle = actualHandle;
  return err;
}

export function sanitizeFailureReason(message) {
  if (typeof message !== 'string') return 'session unavailable';
  const cleaned = message
    .replace(/([?&]token=)[^\s&]+/gi, '$1<redacted>')
    .replace(/\bBearer\s+[A-Za-z0-9._~+/-]+=*/gi, 'Bearer <redacted>')
    .replace(/\s+/g, ' ')
    .trim();
  return cleaned.length > 240 ? `${cleaned.slice(0, 239)}…` : (cleaned || 'session unavailable');
}

/**
 * Classifies a native resume/open failure without ever recommending silent recreation.
 * @returns {{ connectionState: 'busy_elsewhere'|'offline'|'missing', failureCode: string, retryable: boolean, reason: string }}
 */
export function classifySessionFailure(error) {
  const { codes, message } = collectChain(error);

  if (codes.includes('binding_mismatch')) {
    return {
      connectionState: 'offline',
      failureCode: 'binding_mismatch',
      retryable: false,
      reason: sanitizeFailureReason(message),
    };
  }

  if (codes.some(code => BUSY_CODES.has(code)) || BUSY_MESSAGE.test(message)) {
    return {
      connectionState: 'busy_elsewhere',
      failureCode: 'writer_held',
      retryable: true,
      reason: sanitizeFailureReason(message),
    };
  }

  if (codes.includes('account_required') || CREDENTIAL_MESSAGE.test(message)) {
    return {
      connectionState: 'offline',
      failureCode: 'account_required',
      retryable: false,
      reason: sanitizeFailureReason(message),
    };
  }

  if (codes.some(code => OFFLINE_CODES.has(code)) || OFFLINE_MESSAGE.test(message)) {
    return {
      connectionState: 'offline',
      failureCode: 'backend_offline',
      retryable: true,
      reason: sanitizeFailureReason(message),
    };
  }

  if (codes.some(code => MISSING_CODES.has(code)) || MISSING_MESSAGE.test(message)) {
    return {
      connectionState: 'missing',
      failureCode: 'session_missing',
      retryable: false,
      reason: sanitizeFailureReason(message),
    };
  }

  return {
    connectionState: 'offline',
    failureCode: 'resume_failed',
    retryable: true,
    reason: sanitizeFailureReason(message),
  };
}

/**
 * Convenience wrapper returning a normalized `{ code, connectionState, failureCode, retryable, message }`
 * view for `Peers`, `Rooms`, and `dsh-peer` anti-hijack enforcement.
 */
export function classifySessionError(error) {
  const res = classifySessionFailure(error);
  const code = res.failureCode === 'binding_mismatch' || res.failureCode === 'account_required'
    ? res.failureCode
    : res.connectionState;
  return {
    code,
    connectionState: res.connectionState,
    failureCode: res.failureCode,
    retryable: res.retryable,
    message: res.reason,
  };
}

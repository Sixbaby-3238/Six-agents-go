// Shared DSH default provider/model selection policy for Six-agents-go.
// Prevents brand-new `acp:dsh` or native DSH sessions from colliding with
// an unconfigured `deepseek-official` API-key route when the user is signed
// into `deepseek-account` or has another valid route configured.

const ACCOUNT_PROVIDER = 'deepseek-account';
const OFFICIAL_KEY_PROVIDER = 'deepseek-official';

function normalizeOption(raw) {
  if (!raw || typeof raw !== 'object') return null;
  const id = typeof raw.id === 'string' ? raw.id.trim() : '';
  const model = typeof raw.model === 'string' ? raw.model.trim() : '';
  const provider = typeof raw.provider === 'string' ? raw.provider.trim() : '';
  if (!provider && id.includes('/')) {
    const slash = id.indexOf('/');
    return {
      id,
      provider: id.slice(0, slash),
      model: id.slice(slash + 1),
      usable: raw.usable !== false,
    };
  }
  const resolvedModel = model || id;
  if (!resolvedModel) return null;
  return {
    id: id || (provider ? `${provider}/${resolvedModel}` : resolvedModel),
    provider: provider || null,
    model: resolvedModel,
    usable: raw.usable !== false,
  };
}

function splitCandidate(spec) {
  if (!spec) return null;
  if (typeof spec === 'string') {
    const trimmed = spec.trim();
    if (!trimmed) return null;
    if (trimmed.includes('/')) {
      const slash = trimmed.indexOf('/');
      return { provider: trimmed.slice(0, slash), model: trimmed.slice(slash + 1) };
    }
    return { provider: null, model: trimmed };
  }
  if (typeof spec === 'object') {
    const provider = typeof spec.provider === 'string' && spec.provider.trim() ? spec.provider.trim() : null;
    const model = typeof spec.model === 'string' && spec.model.trim() ? spec.model.trim() : null;
    if (!model) return null;
    return { provider, model };
  }
  return null;
}

function matchCandidate(candidate, options) {
  if (!candidate) return null;
  if (candidate.provider) {
    return options.find(
      opt => opt.usable && opt.provider === candidate.provider && opt.model === candidate.model,
    ) ?? null;
  }
  // Unqualified model name: ALWAYS prefer signed-in deepseek-account over key-requiring deepseek-official.
  const accountMatch = options.find(
    opt => opt.usable && opt.provider === ACCOUNT_PROVIDER && opt.model === candidate.model,
  );
  if (accountMatch) return accountMatch;

  const nonOfficialMatch = options.find(
    opt => opt.usable && opt.provider !== OFFICIAL_KEY_PROVIDER && opt.model === candidate.model,
  );
  if (nonOfficialMatch) return nonOfficialMatch;

  return options.find(opt => opt.usable && opt.model === candidate.model) ?? null;
}

/**
 * Resolves the provider/model selection for a newly created DSH session.
 * Never silently falls back to an unusable key-dependent `deepseek-official` route.
 */
export function resolveDshDefaultSelection({
  explicit = null,
  savedDefault = null,
  currentSelection = null,
  availableModels = [],
  accountSignedIn = false,
} = {}) {
  const options = (Array.isArray(availableModels) ? availableModels : [])
    .map(normalizeOption)
    .filter(Boolean);

  // 1. Explicit user-selected provider/model
  const explicitParsed = splitCandidate(explicit);
  if (explicitParsed) {
    const matched = matchCandidate(explicitParsed, options);
    if (matched) return { ok: true, source: 'explicit', selection: matched };
    if (options.length === 0 && explicitParsed.provider) {
      return {
        ok: true,
        source: 'explicit',
        selection: {
          id: `${explicitParsed.provider}/${explicitParsed.model}`,
          provider: explicitParsed.provider,
          model: explicitParsed.model,
          usable: true,
        },
      };
    }
    return {
      ok: false,
      code: 'model_unavailable',
      message: `Requested DSH model "${explicitParsed.provider ? `${explicitParsed.provider}/` : ''}${explicitParsed.model}" is not available on any usable route`,
    };
  }

  // 2. Saved PeerDefaults (only if usable)
  const savedParsed = splitCandidate(savedDefault);
  if (savedParsed) {
    const matched = matchCandidate(savedParsed, options);
    if (matched) return { ok: true, source: 'saved_default', selection: matched };
  }

  // 3. Current DSH default selection (only if usable and not an unusable deepseek-official route)
  const currentParsed = splitCandidate(currentSelection);
  if (currentParsed) {
    const matched = matchCandidate(currentParsed, options);
    if (matched && !(matched.provider === OFFICIAL_KEY_PROVIDER && accountSignedIn)) {
      return { ok: true, source: 'current_default', selection: matched };
    }
  }

  // 4. Signed-in deepseek-account default model
  const accountOption = options.find(opt => opt.usable && opt.provider === ACCOUNT_PROVIDER);
  if (accountOption) {
    return { ok: true, source: 'deepseek_account', selection: accountOption };
  }

  // 5. Any other usable non-official route (e.g. ark-coding-official)
  const anyUsable = options.find(opt => opt.usable && opt.provider !== OFFICIAL_KEY_PROVIDER)
    ?? options.find(opt => opt.usable);
  if (anyUsable) {
    return { ok: true, source: 'usable_route', selection: anyUsable };
  }

  return {
    ok: false,
    code: 'account_required',
    message: 'No usable DSH model route found. Sign in to DeepSeek account or configure a valid provider route instead of unconfigured deepseek-official.',
  };
}

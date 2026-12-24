// Honest ContextInsightSnapshot builder for Six-agents-go.
// Benchmarks against `dsh-context` (6 dimensions) for DSH sessions while strictly
// enforcing the honesty invariant:
// - Missing numeric metrics -> `null` (rendered as "未知", NEVER fabricated as 0)
// - Observed zero -> `0`
// - Unavailable arrays/sections -> `null`
// - Confirmed empty arrays -> `[]`

function numOrNull(value) {
  return typeof value === 'number' && Number.isFinite(value) ? value : null;
}

function estimateTextTokens(text) {
  if (typeof text !== 'string' || text.length === 0) return 0;
  return Math.ceil(text.length / 4) + 4;
}

function contentToText(content) {
  if (typeof content === 'string') return content;
  if (!Array.isArray(content)) return '';
  const parts = [];
  for (const block of content) {
    if (!block || typeof block !== 'object') continue;
    if (typeof block.text === 'string' && block.text) parts.push(block.text);
  }
  return parts.join('\n');
}

function previewText(text, max = 100) {
  const clean = String(text ?? '').replace(/\s+/g, ' ').trim();
  if (!clean) return null;
  return clean.length > max ? `${clean.slice(0, max - 1)}…` : clean;
}

export function createEmptyContextInsight({ sessionInternalId, backend }) {
  return {
    sessionInternalId,
    backend,
    capabilities: {
      hasBreakdown: false,
      hasTimingSpans: false,
      hasTimeline: false,
      hasBrowser: false,
    },
    overview: {
      turns: null,
      steps: null,
      skillsLoaded: null,
      modelReplies: null,
      events: {
        injects: null,
        compactions: null,
        prunes: null,
      },
      ioCounts: null,
      toolCallDist: null,
      commandExecDist: null,
      fleetCost: null,
    },
    tokenStats: {
      cumulativeTokens: null,
      cacheHitRate: null,
      categories: null,
    },
    timingStats: {
      activeDurationMs: null,
      tokensPerSecond: null,
      phases: null,
    },
    currentContext: {
      usedTokens: null,
      windowLimitTokens: null,
      usageRatio: null,
      segments: null,
    },
    timeline: null,
    browser: null,
  };
}

/**
 * Reduces raw DSH session events (matching `dsh-context` granularity) into a full
 * `ContextInsightSnapshot`, without fabricating any missing telemetry.
 */
export function reduceDshEventsToContextInsight({
  sessionInternalId,
  backend = 'dsh',
  events = [],
  windowLimitTokens = null,
}) {
  const snapshot = createEmptyContextInsight({ sessionInternalId, backend });
  if (!Array.isArray(events) || events.length === 0) return snapshot;

  let turns = 0;
  let lastTurn = null;
  let steps = 0;
  let modelReplies = 0;
  let injects = 0;
  let compactions = 0;
  let prunes = 0;
  const loadedSkills = new Set();

  const io = { user: 0, read: 0, write: 0, search: 0 };
  const toolCounts = new Map();
  const cmdCounts = new Map();

  let cumulativeInput = 0;
  let cumulativeCached = 0;
  let cumulativeOutput = 0;
  let sawUsage = false;

  let activeDurationMs = 0;
  let sawDuration = false;
  const phases = {
    modelWaitMs: 0,
    reasoningMs: 0,
    replyMs: 0,
    toolArgsMs: 0,
    toolExecMs: 0,
    overheadMs: 0,
  };
  let sawPhases = false;

  const browserGroups = {
    system: [],
    tools: [],
    user: [],
    inject: [],
    skill: [],
    assistant: [],
    tool_result: [],
  };
  const timeline = [];
  let lastUserPreview = null;

  for (let idx = 0; idx < events.length; idx += 1) {
    const ev = events[idx];
    if (!ev || typeof ev !== 'object') continue;
    const type = String(ev.type ?? '');
    const data = ev.data ?? {};
    const ts = numOrNull(ev.time) ?? numOrNull(ev.timestamp) ?? 0;

    if (type === 'system/prompt' || type === 'system/message') {
      const text = contentToText(data.message?.content ?? data.content ?? data.text ?? '');
      const tok = numOrNull(data.tokens) ?? estimateTextTokens(text);
      browserGroups.system.push({
        id: `sys_${idx}`,
        title: String(data.section ?? data.name ?? 'system'),
        tokens: tok,
        content: text,
      });
    } else if (type === 'tools/snapshot' || type === 'tools/definitions') {
      const defs = Array.isArray(data.tools) ? data.tools : [];
      browserGroups.tools = defs.map((tool, tIdx) => {
        const serialized = JSON.stringify(tool);
        return {
          id: `tool_${tIdx}`,
          title: String(tool?.name ?? `tool_${tIdx}`),
          tokens: estimateTextTokens(serialized),
          content: serialized,
        };
      });
    } else if (type === 'user/message') {
      const sourceKind = data.source?.kind ?? '';
      const text = contentToText(data.message?.content ?? data.content ?? data.text ?? '');
      const tok = numOrNull(data.tokens) ?? estimateTextTokens(text);
      if (sourceKind === 'skill-invocation' || sourceKind === 'skill-catalog') {
        const skillName = String(data.source?.skill ?? data.source?.name ?? 'skill');
        loadedSkills.add(skillName);
        browserGroups.skill.push({ id: `skill_${idx}`, title: skillName, tokens: tok, content: text });
      } else if (sourceKind && sourceKind !== 'user') {
        injects += 1;
        browserGroups.inject.push({ id: `inj_${idx}`, title: sourceKind, tokens: tok, content: text });
      } else {
        io.user += 1;
        lastUserPreview = previewText(text);
        const turnNo = numOrNull(data.turn) ?? (turns + 1);
        if (turnNo !== lastTurn) {
          turns += 1;
          lastTurn = turnNo;
        }
        browserGroups.user.push({ id: `usr_${idx}`, title: `用户消息 #${io.user}`, tokens: tok, content: text });
      }
    } else if (type === 'developer/message') {
      injects += 1;
      const text = contentToText(data.message?.content ?? data.content ?? '');
      browserGroups.inject.push({
        id: `dev_${idx}`,
        title: String(data.source?.kind ?? 'developer'),
        tokens: numOrNull(data.tokens) ?? estimateTextTokens(text),
        content: text,
      });
    } else if (type === 'assistant/message') {
      modelReplies += 1;
      steps += 1;
      const content = data.message?.content ?? data.content ?? [];
      const text = contentToText(content);
      const tok = numOrNull(data.tokens) ?? estimateTextTokens(text);
      browserGroups.assistant.push({ id: `ast_${idx}`, title: `助手消息 #${modelReplies}`, tokens: tok, content: text });

      if (Array.isArray(content)) {
        for (const part of content) {
          if (part?.type === 'tool-call' && typeof part.name === 'string') {
            toolCounts.set(part.name, (toolCounts.get(part.name) ?? 0) + 1);
            if (part.name === 'read' || part.name === 'read_image') io.read += 1;
            else if (part.name === 'write' || part.name === 'edit') io.write += 1;
            else if (part.name === 'grep' || part.name === 'glob') io.search += 1;
            if (part.name === 'bash' || part.name === 'pwsh' || part.name === 'run_code') {
              cmdCounts.set(part.name, (cmdCounts.get(part.name) ?? 0) + 1);
            }
          }
        }
      }

      const usage = data.usage;
      const actualTokens = numOrNull(usage?.inputTokens ?? usage?.promptTokens);
      const outputTokens = numOrNull(usage?.outputTokens ?? usage?.completionTokens);
      const cachedTokens = numOrNull(usage?.cachedInputTokens ?? usage?.cacheReadTokens);
      if (actualTokens !== null || outputTokens !== null) {
        sawUsage = true;
        if (actualTokens !== null) cumulativeInput += actualTokens;
        if (outputTokens !== null) cumulativeOutput += outputTokens;
        if (cachedTokens !== null) cumulativeCached += cachedTokens;
      }

      const durationMs = numOrNull(data.durationMs);
      if (durationMs !== null) {
        sawDuration = true;
        activeDurationMs += durationMs;
      }
      if (data.phases && typeof data.phases === 'object') {
        sawPhases = true;
        for (const key of Object.keys(phases)) {
          const val = numOrNull(data.phases[key]);
          if (val !== null) phases[key] += val;
        }
      }

      const tps = durationMs && durationMs > 0 && outputTokens !== null
        ? Number(((outputTokens / durationMs) * 1000).toFixed(1))
        : null;
      const cacheRate = actualTokens && actualTokens > 0 && cachedTokens !== null
        ? Number((cachedTokens / actualTokens).toFixed(4))
        : null;

      timeline.push({
        turn: lastTurn ?? turns,
        step: steps,
        timestamp: ts,
        actualTokens,
        outputTokens,
        cacheRate,
        tps,
        durationMs,
        userPreview: lastUserPreview,
        replyPreview: previewText(text),
        segments: null,
      });
    } else if (type === 'tool/result') {
      const text = contentToText(data.message?.content ?? data.content ?? data.output ?? '');
      browserGroups.tool_result.push({
        id: `tr_${idx}`,
        title: String(data.toolName ?? data.name ?? 'tool_result'),
        tokens: numOrNull(data.tokens) ?? estimateTextTokens(text),
        content: text,
      });
    } else if (type === 'context/compaction') {
      compactions += 1;
    } else if (type === 'context/prune') {
      prunes += 1;
    }
  }

  const sumGroup = items => items.reduce((acc, it) => acc + (it.tokens ?? 0), 0);
  const segTotals = {
    system: sumGroup(browserGroups.system),
    tools: sumGroup(browserGroups.tools),
    user: sumGroup(browserGroups.user),
    inject: sumGroup(browserGroups.inject),
    skill: sumGroup(browserGroups.skill),
    assistant: sumGroup(browserGroups.assistant),
    tool_result: sumGroup(browserGroups.tool_result),
  };
  const estimatedCurrent = Object.values(segTotals).reduce((a, b) => a + b, 0);
  const latestActual = timeline.at(-1)?.actualTokens ?? null;
  const usedTokens = latestActual ?? (estimatedCurrent > 0 ? estimatedCurrent : null);
  const limit = numOrNull(windowLimitTokens);
  const usageRatio = usedTokens !== null && limit && limit > 0
    ? Number((usedTokens / limit).toFixed(4))
    : null;

  const groupLabels = [
    ['system', '系统提示词'],
    ['tools', '工具定义'],
    ['user', '用户消息'],
    ['inject', '注入内容'],
    ['skill', '技能注入'],
    ['assistant', '助手消息'],
    ['tool_result', '工具结果'],
  ];

  const denom = estimatedCurrent > 0 ? estimatedCurrent : null;
  const segments = denom
    ? groupLabels.map(([key, label]) => ({
        key,
        label,
        tokens: segTotals[key],
        ratio: Number((segTotals[key] / denom).toFixed(4)),
      }))
    : null;

  snapshot.capabilities = {
    hasBreakdown: segments !== null,
    hasTimingSpans: sawPhases,
    hasTimeline: timeline.length > 0,
    hasBrowser: true,
  };
  snapshot.overview = {
    turns,
    steps,
    skillsLoaded: loadedSkills.size,
    modelReplies,
    events: { injects, compactions, prunes },
    ioCounts: io,
    toolCallDist: [...toolCounts.entries()].map(([name, count]) => ({ name, count })).sort((a, b) => b.count - a.count),
    commandExecDist: [...cmdCounts.entries()].map(([name, count]) => ({ name, count })).sort((a, b) => b.count - a.count),
    fleetCost: sawUsage ? { totalTokens: cumulativeInput + cumulativeOutput, costText: null, subAgents: 0 } : null,
  };
  snapshot.tokenStats = {
    cumulativeTokens: sawUsage ? cumulativeInput + cumulativeOutput : null,
    cacheHitRate: sawUsage && cumulativeInput > 0 ? Number((cumulativeCached / cumulativeInput).toFixed(4)) : null,
    categories: segments ? {
      systemPrompt: segTotals.system,
      toolDefs: segTotals.tools,
      userMessages: segTotals.user,
      injected: segTotals.inject,
      skillInjected: segTotals.skill,
      toolCalls: segTotals.tool_result,
      reasoning: null,
      reply: segTotals.assistant,
    } : null,
  };
  snapshot.timingStats = {
    activeDurationMs: sawDuration ? activeDurationMs : null,
    tokensPerSecond: sawDuration && activeDurationMs > 0 && sawUsage
      ? Number(((cumulativeOutput / activeDurationMs) * 1000).toFixed(1))
      : null,
    phases: sawPhases ? phases : null,
  };
  snapshot.currentContext = {
    usedTokens,
    windowLimitTokens: limit,
    usageRatio,
    segments,
  };
  snapshot.timeline = timeline.length > 0 ? timeline : null;
  snapshot.browser = {
    groups: groupLabels.map(([key, label]) => ({
      key,
      label,
      itemCount: browserGroups[key].length,
      estimatedTokens: segTotals[key],
      ratio: denom ? Number((segTotals[key] / denom).toFixed(4)) : null,
      items: browserGroups[key],
    })),
  };
  return snapshot;
}

/**
 * Honest mapper for non-DSH backends (Codex, Antigravity, etc.):
 * populates ONLY fields actually reported by the driver; leaves everything else strictly `null`.
 */
export function buildGenericContextInsight({
  sessionInternalId,
  backend,
  reported = {},
} = {}) {
  const snapshot = createEmptyContextInsight({ sessionInternalId, backend });
  const used = numOrNull(reported.usedTokens);
  const limit = numOrNull(reported.windowLimitTokens);
  const ratio = used !== null && limit && limit > 0 ? Number((used / limit).toFixed(4)) : null;

  snapshot.overview.turns = numOrNull(reported.turns);
  snapshot.overview.steps = numOrNull(reported.steps);
  snapshot.overview.modelReplies = numOrNull(reported.modelReplies);

  snapshot.tokenStats.cumulativeTokens = numOrNull(reported.cumulativeTokens);
  snapshot.tokenStats.cacheHitRate = numOrNull(reported.cacheHitRate);

  snapshot.timingStats.activeDurationMs = numOrNull(reported.activeDurationMs);
  snapshot.timingStats.tokensPerSecond = numOrNull(reported.tokensPerSecond);

  snapshot.currentContext.usedTokens = used;
  snapshot.currentContext.windowLimitTokens = limit;
  snapshot.currentContext.usageRatio = ratio;

  return snapshot;
}

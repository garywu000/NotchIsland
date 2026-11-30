// Pure simulator port of IslandCore. Times are seconds and frames use top-left coordinates.

function transientKind(islandWidth, extraHeight, bottomRadius, tier, duration,
  acceptsClicks = false, hasInteractiveControls = false) {
  return Object.freeze({
    islandWidth, extraHeight, bottomRadius, acceptsClicks, hasInteractiveControls, tier, duration,
  });
}

export const TRANSIENT_KINDS = Object.freeze({
  volume: transientKind(224, 32, 22, 2, 1.5),
  brightness: transientKind(224, 32, 22, 2, 1.5),
  charging: transientKind(272, 32, 22, 1, 2.5),
  lowBattery: transientKind(272, 32, 22, 3, 4),
  bluetooth: transientKind(305, 6, 14, 1, 3),
  inputSource: transientKind(224, 32, 22, 2, 1.2),
  timerFinished: transientKind(272, 32, 22, 3, 6, true),
  screenshot: transientKind(272, 88, 22, 2, 6, true, true),
  meeting: transientKind(360, 32, 22, 3, 10, true, true),
  activity: transientKind(272, 32, 22, 2, 4, true, true),
  privacy: transientKind(340, 46, 22, 2, 3, true, true),
  systemAlert: transientKind(420, 46, 22, 3, 8, true, true),
  capsLock: transientKind(224, 32, 22, 2, 1.2),
  spaceSwitch: transientKind(224, 32, 22, 2, 1.2),
  copied: transientKind(299, 6, 14, 0, 1),
});

export const DEFAULT_CONFIG = Object.freeze({
  hoverOpenDwell: 0.3,
  anticipationDelay: 0.1,
  settleSpeed: 180,
  settleCheckDelay: 0.05,
  exitMargin: 22,
  exitGrace: 0.24,
  swipeCommitDistance: 40,
  swipeMaxStretch: 24,
  tabSwipeDistance: 40,
  axisLockDistance: 8,
  axisLockRatio: 1.5,
});

export const VISIBLE_TABS = Object.freeze(['now', 'clipboard', 'shelf', 'menuBar']);
const FLOATING_TABS = VISIBLE_TABS.slice(0, -1);
const HIDDEN_TABS = ['mirror', 'notes', 'audio'];
const DEFAULT_COMPACT_STYLE = { type: 'wings', leading: 67.5, trailing: 67.5 };
const DEFAULT_EXPANDED_HEIGHT = 170;
const TIMER_IDS = ['settle', 'anticipation', 'dwellOpen', 'exitGrace', 'transientExpire'];

export function transientKindOf(event) {
  switch (event.kind) {
    case 'fullyCharged':
    case 'notCharging':
    case 'notice': return 'charging';
    case 'bluetoothConnected': return 'bluetooth';
    case 'screenshotTaken': return 'screenshot';
    case 'meetingStarting': return 'meeting';
    case 'activityFinished':
    case 'agentFinished': return 'activity';
    case 'captureStarted': return 'privacy';
    default: return event.kind;
  }
}

export function createGeometry({ screenWidth = 1512, screenHeight = 982 } = {}) {
  return {
    screenWidth,
    screenHeight,
    notch: { x: screenWidth / 2 - 92.5, y: 0, width: 185, height: 32 },
    menuBarHeight: 32,
  };
}

export function layoutSpec(presentation, geometry, {
  compactStyle = DEFAULT_COMPACT_STYLE,
  expandedHeight = DEFAULT_EXPANDED_HEIGHT,
  stretch = 0,
} = {}) {
  const { notch, screenWidth, isFloating } = geometry;
  const midX = notch.x + notch.width / 2;
  let { x, y, width, height } = notch;
  let bottomRadius = 10;
  let earRadius = 0;

  switch (presentation.type) {
    case 'compact':
      earRadius = 8;
      if (compactStyle.type === 'chin') {
        height += 22;
        bottomRadius = 16;
      } else {
        const { leading, trailing } = compactStyle;
        x -= leading;
        width += leading + trailing;
        if (Math.min(leading, trailing) > 0 && Math.max(leading, trailing) < 28) earRadius = 5;
      }
      break;
    case 'anticipation': {
      const base = layoutSpec({ type: presentation.compactUnderneath ? 'compact' : 'idle' },
        geometry, { compactStyle });
      x = base.x - 8;
      width = base.width + 16;
      height = base.height + 7;
      bottomRadius = base.bottomRadius;
      earRadius = 8;
      break;
    }
    case 'transient': {
      const kind = TRANSIENT_KINDS[presentation.kind];
      width = kind.islandWidth;
      x = midX - width / 2;
      height += kind.extraHeight;
      bottomRadius = kind.bottomRadius;
      earRadius = 8;
      break;
    }
    case 'dropTarget':
      height += 88;
      bottomRadius = 20;
      break;
    case 'expanded':
      x = midX - 240;
      width = 480;
      height = expandedHeight;
      bottomRadius = 28;
      earRadius = 8;
      break;
  }

  if (width > screenWidth) {
    x = 0;
    width = screenWidth;
  }
  height += stretch;
  if (isFloating) {
    earRadius = 0;
    bottomRadius = Math.min(28, height / 2);
    if (presentation.type === 'dropTarget') {
      x = midX - 90;
      width = 180;
    }
  }
  return { x, y, width, height, bottomRadius, earRadius };
}

function withinAge(age, duration) {
  return age >= 0 && age < duration;
}

// Live activities are tagged records with the fields of their Swift payload at the top level.
// Internal externals (including Keep Awake) carry isInternal: true.
export function createActivityCenter() {
  const activities = new Map();
  let externalActivities = [];
  let mediaPausedAt = null;

  return {
    update(activity, now) {
      if (activity.kind === 'external') {
        externalActivities = externalActivities.filter(({ id }) => id !== activity.id);
        externalActivities.push(activity);
        externalActivities.sort((a, b) => b.updated - a.updated);
        return;
      }
      if (activity.kind === 'nowPlaying') {
        mediaPausedAt = activity.isPlaying ? null : (mediaPausedAt ?? now);
      }
      activities.set(activity.kind, activity);
    },
    remove(kind) {
      activities.delete(kind);
      if (kind === 'external') externalActivities = [];
      if (kind === 'nowPlaying') mediaPausedAt = null;
    },
    primary(now, { dismissedMeetings, hideNowPlaying = false } = {}) {
      const agent = activities.get('agent');
      if (agent?.state === 'needsInput') return agent;

      const timer = activities.get('timer');
      if (timer && timer.pausedRemaining == null && timer.endDate > now) return timer;

      const external = externalActivities.find(activity => activity.isInternal === true
        || withinAge(now - activity.updated, activity.state === 'running' ? 600 : 8));
      if (external) return external;

      if (agent?.state === 'working') return agent;
      if ((agent?.state === 'done' || agent?.state === 'failed') && agent.finishedAt != null) {
        const age = now - agent.finishedAt;
        if (age >= 0 && age <= 8) return agent;
      }

      const meeting = activities.get('upcomingEvent');
      const visible = meeting && !dismissedMeetings?.has(meeting.id)
        && now >= meeting.start - 3600 && now < meeting.end;
      if (visible && now >= meeting.start - 600 && now < meeting.start + 300) return meeting;

      const media = hideNowPlaying ? null : activities.get('nowPlaying');
      if (media?.isPlaying) return media;
      if (visible) return meeting;
      if (timer?.pausedRemaining > 0 && timer.pausedAt != null && withinAge(now - timer.pausedAt, 30)) {
        return timer;
      }
      if (media && mediaPausedAt != null && withinAge(now - mediaPausedAt, 30)) return media;
      return null;
    },
  };
}

function contains(frame, { x, y }, margin = 0) {
  // Swift's CGRect contains its minimum edges and excludes its maximum edges.
  // Reflecting AppKit's y axis reverses which vertical edge is included.
  return x >= frame.x - margin && x < frame.x + frame.width + margin
    && y > frame.y - margin && y <= frame.y + frame.height + margin;
}

function sameFields(a, b) {
  const keys = Object.keys(a);
  return keys.length === Object.keys(b).length && keys.every(key => a[key] === b[key]);
}

export function createIslandMachine({
  geometry,
  config = DEFAULT_CONFIG,
  compactStyle = DEFAULT_COMPACT_STYLE,
  now = 0,
}) {
  geometry = structuredClone(geometry);
  config = { ...DEFAULT_CONFIG, ...config };
  compactStyle = { ...compactStyle };
  const tabs = geometry.isFloating ? FLOATING_TABS : VISIBLE_TABS;
  const timers = new Map();
  const listeners = new Set();
  const idle = Object.freeze({ type: 'idle' });
  const compact = Object.freeze({ type: 'compact' });
  let presentation = idle;
  let currentTransient = null;
  let pendingSystemAlerts = [];
  let pendingBluetooth = null;
  let transientHovered = false;
  let expandedHeight = DEFAULT_EXPANDED_HEIGHT;
  let stretch = 0;
  let lastTab = 'now';
  let hasLiveActivity = false;
  let isFullScreen = false;
  let disabledPopups = new Set();
  let dragPrevious = null;
  let pointer = null;
  let gesture = null;

  const rest = () => hasLiveActivity && !isFullScreen ? compact : idle;
  const isExpanded = () => presentation.type === 'expanded';
  const spec = () => layoutSpec(presentation, geometry, { compactStyle, expandedHeight, stretch });
  const showingKind = () => currentTransient && transientKindOf(currentTransient);

  function schedule(id, after) {
    timers.delete(id);
    timers.set(id, now + after);
    return [{ type: 'schedule', id, after }];
  }

  function cancel(id) {
    return timers.delete(id) ? [{ type: 'cancel', id }] : [];
  }

  function cancelDwell() {
    return [...cancel('settle'), ...cancel('anticipation'), ...cancel('dwellOpen')];
  }

  function enqueueSystemAlert(event, atHead = false) {
    const queue = pendingSystemAlerts.length === 3 ? pendingSystemAlerts.slice(1) : pendingSystemAlerts;
    pendingSystemAlerts = atHead ? [event, ...queue] : [...queue, event];
  }

  function nextSystemAlert() {
    if (pendingSystemAlerts.length === 0) return [];
    const [event, ...remaining] = pendingSystemAlerts;
    pendingSystemAlerts = remaining;
    return showTransient(event);
  }

  function endTransient() {
    currentTransient = null;
    if (presentation.type === 'transient') presentation = rest();
    if (pendingSystemAlerts.length > 0) return nextSystemAlert();
    transientHovered = false;
    if (pendingBluetooth) {
      const event = pendingBluetooth;
      pendingBluetooth = null;
      return showTransient(event);
    }
    return [];
  }

  function transition(next) {
    gesture = null;
    currentTransient = null;
    transientHovered = false;
    pendingBluetooth = null;
    presentation = next;
    stretch = 0;
    return [...TIMER_IDS.flatMap(cancel), ...nextSystemAlert()];
  }

  function close() {
    if (HIDDEN_TABS.includes(lastTab)) lastTab = 'now';
    return transition(rest());
  }

  function open(mode) {
    return transition({ type: 'expanded', mode, tab: lastTab });
  }

  function startDwell() {
    return [
      ...cancel('settle'),
      ...schedule('anticipation', config.anticipationDelay),
      ...schedule('dwellOpen', config.hoverOpenDwell),
    ];
  }

  function movePointer(sample) {
    let speed = 0;
    if (pointer && sample.time >= pointer.time) {
      const distance = Math.hypot(sample.x - pointer.x, sample.y - pointer.y);
      const elapsed = sample.time - pointer.time;
      speed = elapsed > 0 ? distance / elapsed : (distance === 0 ? 0 : Infinity);
    }
    pointer = sample;

    if (presentation.type === 'transient' || presentation.mode === 'pinned') return [];
    if (isExpanded()) {
      if (contains(spec(), sample, config.exitMargin)) return cancel('exitGrace');
      return timers.has('exitGrace') ? [] : schedule('exitGrace', config.exitGrace);
    }
    if (sample.buttonsDown || !contains(spec(), sample)) return close();
    if (timers.has('dwellOpen')) return [];
    return speed > config.settleSpeed ? schedule('settle', config.settleCheckDelay) : startDwell();
  }

  function timerFired(id) {
    if (!timers.delete(id)) return [];
    switch (id) {
      case 'settle':
        if (!isExpanded() && pointer && !pointer.buttonsDown
          && contains(spec(), pointer) && !timers.has('dwellOpen')) return startDwell();
        break;
      case 'anticipation':
        if (!isExpanded() && timers.has('dwellOpen')) {
          presentation = { type: 'anticipation', compactUnderneath: hasLiveActivity };
        }
        break;
      case 'dwellOpen':
        if (!isExpanded()) return open('hover');
        break;
      case 'exitGrace':
        if (presentation.mode === 'hover') return close();
        break;
      case 'transientExpire':
        return endTransient();
    }
    return [];
  }

  function scroll(dx, dy, phase) {
    if (presentation.type === 'transient') return [];
    if (phase === 'cancelled') {
      gesture = null;
      stretch = 0;
      return [];
    }
    if (phase === 'began') {
      gesture = { x: 0, y: 0, axis: null, committed: false };
      stretch = 0;
    }
    if (!gesture) return [];
    const active = gesture;
    try {
      if (active.committed) return [];
      if (active.axis !== 'vertical') active.x += dx;
      if (active.axis !== 'horizontal') active.y += dy;
      if (!active.axis) {
        const x = Math.abs(active.x);
        const y = Math.abs(active.y);
        if (Math.max(x, y) >= config.axisLockDistance) {
          if (x >= config.axisLockRatio * y) active.axis = 'horizontal';
          else if (y >= config.axisLockRatio * x) active.axis = 'vertical';
        }
      }

      if (active.axis === 'vertical') {
        if (isExpanded()) {
          if (active.y <= -config.swipeCommitDistance) {
            active.committed = true;
            return [...close(), { type: 'haptic', kind: 'alignment' }];
          }
        } else {
          if (active.y >= config.swipeCommitDistance) {
            active.committed = true;
            return [...open('pinned'), { type: 'haptic', kind: 'alignment' }];
          }
          const limit = config.swipeMaxStretch;
          stretch = active.y > 0 && limit > 0
            ? limit * (1 - 1 / (active.y * 0.55 / limit + 1))
            : 0;
        }
      }

      if (active.axis === 'horizontal' && isExpanded() && Math.abs(active.x) >= config.tabSwipeDistance) {
        active.committed = true;
        const index = Math.max(0, tabs.indexOf(presentation.tab));
        const nextIndex = Math.max(0, Math.min(tabs.length - 1, index + (active.x > 0 ? -1 : 1)));
        if (nextIndex !== index || presentation.tab === 'mirror') {
          lastTab = tabs[nextIndex];
          presentation = { ...presentation, tab: lastTab };
          return [{ type: 'haptic', kind: 'alignment' }];
        }
      }
      return [];
    } finally {
      gesture = phase === 'ended' ? null : active;
      if (phase === 'ended') stretch = 0;
    }
  }

  function showTransient(event) {
    const kind = transientKindOf(event);
    if (disabledPopups.has(kind)) return [];
    const showing = showingKind();
    const properties = TRANSIENT_KINDS[kind];
    if (showing) {
      if (showing === 'systemAlert' && kind === 'systemAlert') {
        enqueueSystemAlert(event);
        return [];
      }
      const priority = properties.tier;
      const currentPriority = TRANSIENT_KINDS[showing].tier;
      if (priority < currentPriority || (transientHovered && priority === currentPriority)) {
        if (kind === 'systemAlert') enqueueSystemAlert(event);
        if (kind === 'bluetooth') pendingBluetooth = event;
        return [];
      }
      if (showing === 'systemAlert') enqueueSystemAlert(currentTransient, true);
      if (showing === 'bluetooth' && priority > currentPriority) pendingBluetooth = currentTransient;
    }
    if (kind === 'bluetooth') pendingBluetooth = null;
    const effects = [];
    if (!isExpanded()) {
      effects.push(...cancelDwell());
      presentation = { type: 'transient', kind };
      gesture = null;
      stretch = 0;
    }
    currentTransient = event;
    if (transientHovered && properties.acceptsClicks) return effects;
    transientHovered = false;
    return [...effects, ...schedule('transientExpire', properties.duration)];
  }

  function updateBluetoothBattery({ name, symbol, percent }) {
    if (!(percent >= 0 && percent <= 100)) return;
    const matches = event => event && transientKindOf(event) === 'bluetooth'
      && event.name === name && event.symbol === symbol && event.batteryPercent !== percent;
    if (matches(currentTransient)) currentTransient = { ...currentTransient, batteryPercent: percent };
    if (matches(pendingBluetooth)) pendingBluetooth = { ...pendingBluetooth, batteryPercent: percent };
  }

  function applyPreferences(input) {
    const next = { ...DEFAULT_CONFIG, ...input.config };
    const effects = [];
    if (!sameFields(config, next)) {
      config = next;
      effects.push(...cancelDwell());
      if (presentation.type === 'anticipation') presentation = rest();
    }
    disabledPopups = new Set(input.disabledPopups);
    if (disabledPopups.has('bluetooth')) pendingBluetooth = null;
    if (disabledPopups.has('systemAlert')) clearAlerts();
    if (currentTransient && disabledPopups.has(showingKind())) {
      effects.push(...cancel('transientExpire'), ...endTransient());
    }
    return effects;
  }

  function clearAlerts() {
    if (pendingSystemAlerts.length) pendingSystemAlerts = [];
  }

  function applyCompactStyle(style) {
    if (!sameFields(compactStyle, style)) compactStyle = { ...style };
  }

  function dropTargetInput(input) {
    switch (input.type) {
      case 'fileDragExited':
      case 'escape':
        presentation = dragPrevious ?? rest();
        dragPrevious = null;
        if (presentation.mode === 'hover' && pointer) return movePointer(pointer);
        break;
      case 'pointerMoved':
        pointer = { x: input.x, y: input.y, time: now, buttonsDown: input.buttonsDown };
        break;
      case 'filesDropped':
        dragPrevious = null;
        lastTab = 'shelf';
        return open('pinned');
      case 'activityChanged':
        hasLiveActivity = input.isLive;
        break;
      case 'compactStyleChanged':
        applyCompactStyle(input.style);
        break;
    }
    return [];
  }

  function dispatch(input) {
    if (input.type === 'preferencesChanged') return applyPreferences(input);
    if (input.type === 'fullScreenChanged') {
      if (input.isFullScreen === isFullScreen) return [];
      clearAlerts();
      isFullScreen = input.isFullScreen;
      dragPrevious = null;
      pointer = null;
      return close();
    }
    if (isFullScreen) {
      if (input.type === 'activityChanged') hasLiveActivity = input.isLive;
      if (input.type === 'compactStyleChanged') applyCompactStyle(input.style);
      return [];
    }
    if (presentation.type === 'dropTarget') return dropTargetInput(input);
    switch (input.type) {
      case 'fileDragApproached':
        dragPrevious = isExpanded() ? presentation : null;
        clearAlerts();
        return transition({ type: 'dropTarget' });
      case 'pointerMoved':
        return movePointer({ x: input.x, y: input.y, time: now, buttonsDown: input.buttonsDown });
      case 'click': {
        const inside = contains(spec(), input);
        if (presentation.mode === 'pinned' && presentation.tab === 'notes' && !inside) return [];
        if (isExpanded()) return close();
        if (inside && presentation.type === 'transient' && presentation.kind === 'timerFinished') return close();
        if (inside) return [...open('pinned'), { type: 'haptic', kind: 'levelChange' }];
        break;
      }
      case 'backgroundTapped':
        if (presentation.mode === 'hover') {
          presentation = { ...presentation, mode: 'pinned' };
          return cancel('exitGrace');
        }
        break;
      case 'escape':
      case 'collapseTapped':
        if (input.type === 'escape' && TRANSIENT_KINDS[showingKind()]?.acceptsClicks) {
          return [...cancel('transientExpire'), ...endTransient()];
        }
        if (isExpanded() || (presentation.type === 'transient'
          && TRANSIENT_KINDS[presentation.kind].hasInteractiveControls)) return close();
        break;
      case 'scroll':
        // The native controller filters wheel and momentum samples before dispatch.
        if (['began', 'changed', 'ended', 'cancelled'].includes(input.phase)) {
          return scroll(input.dx, input.dy, input.phase);
        }
        break;
      case 'selectTab':
        if (tabs.includes(input.tab) || HIDDEN_TABS.includes(input.tab)) {
          lastTab = input.tab;
          if (isExpanded() && presentation.tab !== lastTab) presentation = { ...presentation, tab: lastTab };
        }
        break;
      case 'timerFired':
        return timerFired(input.id);
      case 'discardQueuedSystemAlerts':
        clearAlerts();
        break;
      case 'discardQueuedStuckAlerts': {
        const queue = pendingSystemAlerts.filter(({ alert }) =>
          alert?.kind !== 'stuckApp' || alert.app.pid !== input.pid);
        if (queue.length !== pendingSystemAlerts.length) pendingSystemAlerts = queue;
        break;
      }
      case 'transientHover':
        if (TRANSIENT_KINDS[showingKind()]?.acceptsClicks && transientHovered !== input.hovered) {
          transientHovered = input.hovered;
          return transientHovered ? cancel('transientExpire') : schedule('transientExpire', 2);
        }
        break;
      case 'transient':
        return showTransient(structuredClone(input.event));
      case 'bluetoothBatteryUpdated':
        updateBluetoothBattery(input);
        break;
      case 'activityChanged':
        hasLiveActivity = input.isLive;
        if (presentation === idle || presentation === compact) presentation = rest();
        break;
      case 'togglePinned':
        return isExpanded() ? close() : open('pinned');
      case 'compactStyleChanged':
        applyCompactStyle(input.style);
        break;
    }
    return [];
  }

  function nextTimer() {
    let earliest = null;
    for (const timer of timers) {
      if (!earliest || timer[1] < earliest[1]) earliest = timer;
    }
    return earliest;
  }

  function nextDeadline() {
    return nextTimer()?.[1] ?? null;
  }

  // Notify per transition so a single advance can expose anticipation, then expansion.
  // Raw pointer and gesture samples alone do not change the view.
  function snapshot() {
    return [
      presentation, currentTransient, pendingSystemAlerts, expandedHeight, stretch, lastTab,
      compactStyle, hasLiveActivity, isFullScreen, nextDeadline(),
    ];
  }

  function notify(previous) {
    if (snapshot().some((value, index) => value !== previous[index])) {
      for (const listener of [...listeners]) listener(machine);
    }
  }

  const machine = {
    send(input, time) {
      const previous = snapshot();
      now = time;
      const effects = dispatch(input);
      notify(previous);
      return effects;
    },
    advance(time) {
      const effects = [];
      let timer = nextTimer();
      while (timer && timer[1] <= time) {
        const previous = snapshot();
        now = timer[1];
        effects.push(...dispatch({ type: 'timerFired', id: timer[0] }));
        notify(previous);
        timer = nextTimer();
      }
      now = time;
      return effects;
    },
    nextDeadline,
    get presentation() { return { ...presentation }; },
    get currentTransient() { return structuredClone(currentTransient); },
    get pendingSystemAlerts() { return structuredClone(pendingSystemAlerts); },
    get spec() { return spec(); },
    get expandedHeight() { return expandedHeight; },
    get stretch() { return stretch; },
    get isExpanded() { return isExpanded(); },
    get lastTab() { return lastTab; },
    setCompactStyle(style) {
      const previous = snapshot();
      applyCompactStyle(style);
      notify(previous);
    },
    setExpandedHeight(contentHeight) {
      const previous = snapshot();
      expandedHeight = Math.min(420, Math.max(176, Math.round(contentHeight + 96)));
      notify(previous);
    },
    subscribe(listener) {
      listeners.add(listener);
      return () => listeners.delete(listener);
    },
  };
  return machine;
}

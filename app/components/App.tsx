'use client'

import { Fragment, type ReactNode, useCallback, useEffect, useLayoutEffect, useRef, useState } from 'react'
import { FlickerSpinner } from 'flicker-dot'
import styles from './landing.module.css'
import { AMBER, BackIcon, Chevron, ClaudeIcon, CodexIcon, Colon, ContainerIcon, DotGrid, OpenIcon, PauseIcon, PlayIcon, ServiceIcon, VercelIcon } from './icons'
import { type AppLanguageCode, type Localizer, localizer } from './languages'
import { GET_IT, TERMINAL } from './sections'
import {
  type Agent,
  type Server,
  type ServerSort,
  SERVERS,
  SERVER_SORTS,
  OTHER_APPS,
  OTHER_MEMORY,
  SYSTEM_MEMORY,
  cpuBars,
  formatMemory,
  formatTotal,
  memoryChart,
  pausedServer,
  portColor,
  serverResources,
  serverSections,
  shortBranch,
  sortServers,
  stoppedPorts,
} from './servers'

// A working copy of the WhatThePort popover. Scrolling picks the view for each
// section; clicking around works like the real app until the next section.

type SavedProfile = { id: number; name: string; directory: string; port: string; command: string; framework?: string }

type View =
  | { name: 'savedEditor'; id?: number; prefillPort?: string }
  | { name: 'list' }
  | { name: 'detail'; port: string }
  | { name: 'cleanUp' }
  | { name: 'pauseMany' }

const SECTION_VIEWS: View[] = [
  { name: 'list' },
  { name: 'detail', port: '3000' },
  { name: 'detail', port: '6006' },
  { name: 'cleanUp' },
  { name: 'list' },
  { name: 'list' },
  { name: 'list' },
  { name: 'list' },
]

// The Terminal section shows `wtp` instead, and the last section the dot matrix.
const opensPopover = (section: number) => section !== GET_IT && section !== TERMINAL

const ramShare = (mb: number) => `${((mb / SYSTEM_MEMORY) * 100).toFixed(1)}%`

const normalizeDemoDir = (dir: string) => dir.trim().replace(/\/+$/, '')

function serverCustomNameKey(server: Server) {
  const serverDir = server.info.find(([k]) => k === 'Folder')?.[1] ?? server.name
  return `${server.port}|${normalizeDemoDir(serverDir)}`
}

function matchesSavedProfile(profile: SavedProfile, server: Server) {
  if (server.container || server.port !== profile.port) return false
  const serverDir = server.info.find(([k]) => k === 'Folder')?.[1]
  if (!serverDir) return true
  const a = normalizeDemoDir(profile.directory)
  const b = normalizeDemoDir(serverDir)
  return a === b || b.startsWith(`${a}/`)
}

function synthesizeSavedServer(profile: SavedProfile): Server {
  return {
    port: profile.port,
    name: profile.name,
    branch: profile.name,
    status: 'on',
    memory: 248,
    cpu: 3,
    cpuNote: 'quiet',
    uptime: 'up <1m',
    startedMinutesAgo: 0,
    context: { text: `${profile.name.replaceAll('-', ' ')} · up <1m` },
    lines: (l) => ({
      context: `${profile.name.replaceAll('-', ' ')} · ${l.format('up %@', l.duration(0, true))}`,
      running: l.duration(0),
    }),
    chart: 'steady',
    spark: 'M0 12 L4 11.5 L8 12 L12 11 L16 11.5 L20 11 L24 11.5 L28 11 L32 10.5 L36 11 L40 10.5 L44 10.5',
    processes: [{ pid: 61200 + profile.id, command: profile.command, memory: 248, cpu: 3 }],
    info: [
      ['Folder', profile.directory],
      ...(profile.framework ? ([['Framework', profile.framework]] as [string, string][]) : []),
      ['Command', profile.command],
      ['PID', String(61200 + profile.id)],
      ['Started', 'Just now'],
    ],
  }
}

const suggested = (allServers: Server[], running: string[], paused: string[] = []) =>
  allServers.filter((s) => s.cleanUp?.suggested && running.includes(s.port) && !paused.includes(s.port)).map((s) => s.port)

export function useDemo(section: number) {
  const [running, setRunning] = useState(() => SERVERS.map((s) => s.port))
  const [paused, setPaused] = useState<string[]>([])
  const [sort, setSort] = useState<ServerSort>('port')
  const [view, setView] = useState<View>(SECTION_VIEWS[section])
  const [direction, setDirection] = useState(1)
  const [open, setOpen] = useState(opensPopover(section))
  const [selected, setSelected] = useState(() => suggested(SERVERS, SERVERS.map((s) => s.port)))
  const [saved, setSaved] = useState<SavedProfile[]>([])
  const [customNames, setCustomNames] = useState<Record<string, string>>({})
  const [startingSaved, setStartingSaved] = useState<number[]>([])
  const [spawnedServers, setSpawnedServers] = useState<Server[]>([])
  const startTimers = useRef<Map<number, ReturnType<typeof setTimeout>>>(new Map())
  const nextSavedID = useRef(1)

  const allKnownServers = [
    ...SERVERS.filter((s) => !spawnedServers.some((c) => c.port === s.port)),
    ...spawnedServers,
  ]

  useEffect(() => {
    const timers = startTimers.current
    return () => timers.forEach((t) => clearTimeout(t))
  }, [])

  const addSaved = useCallback((profile: Omit<SavedProfile, 'id'>) => {
    const id = nextSavedID.current++
    setSaved((current) => [...current, { ...profile, id }])
    return id
  }, [])

  const updateSaved = useCallback((id: number, profile: Omit<SavedProfile, 'id'>) => {
    setSaved((current) => current.map((p) => (p.id === id ? { ...profile, id } : p)))
    setCustomNames((current) => ({ ...current, [`${profile.port}|${normalizeDemoDir(profile.directory)}`]: profile.name }))
    setSpawnedServers((current) =>
      current.map((s) => (s.processes[0]?.pid === 61200 + id ? synthesizeSavedServer({ ...profile, id }) : s)),
    )
  }, [])

  const removeSaved = useCallback((id: number) => {
    const timer = startTimers.current.get(id)
    if (timer) {
      clearTimeout(timer)
      startTimers.current.delete(id)
    }
    setStartingSaved((current) => current.filter((x) => x !== id))
    setSaved((current) => current.filter((p) => p.id !== id))
  }, [])

  const startSaved = useCallback((profile: SavedProfile) => {
    if (startTimers.current.has(profile.id)) return
    setStartingSaved((current) => [...current, profile.id])
    const timer = setTimeout(() => {
      startTimers.current.delete(profile.id)
      setStartingSaved((current) => current.filter((x) => x !== profile.id))
      if (SERVERS.some((s) => matchesSavedProfile(profile, s))) {
        setSpawnedServers((current) => current.filter((s) => s.port !== profile.port))
      } else {
        setSpawnedServers((current) => [
          ...current.filter((s) => s.port !== profile.port),
          synthesizeSavedServer(profile),
        ])
      }
      setRunning((current) => (current.includes(profile.port) ? current : [...current, profile.port]))
      setPaused((current) => current.filter((p) => p !== profile.port))
    }, 650)
    startTimers.current.set(profile.id, timer)
  }, [])

  const stopSaved = useCallback((profile: SavedProfile) => {
    const timer = startTimers.current.get(profile.id)
    if (timer) {
      clearTimeout(timer)
      startTimers.current.delete(profile.id)
    }
    setStartingSaved((current) => current.filter((x) => x !== profile.id))
    const ports = stoppedPorts(allKnownServers, [profile.port])
    setRunning((current) => current.filter((p) => !ports.includes(p)))
    setPaused((current) => current.filter((p) => !ports.includes(p)))
  // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [spawnedServers])

  const customNameForServer = useCallback((server: Server) => {
    if (server.container) return undefined
    const existing = saved.find((p) => matchesSavedProfile(p, server))
    if (existing) return existing.name
    return customNames[serverCustomNameKey(server)]
  }, [saved, customNames])

  const renameSavedForServer = useCallback((server: Server, nextName: string) => {
    const trimmed = nextName.trim()
    if (!trimmed || server.container) return
    const key = serverCustomNameKey(server)
    setCustomNames((current) => ({ ...current, [key]: trimmed }))
    setSaved((current) => {
      const existing = current.find((p) => matchesSavedProfile(p, server))
      if (!existing) return current
      return current.map((p) => (p.id === existing.id ? { ...p, name: trimmed } : p))
    })
  }, [])

  const toggleBookmark = useCallback((server: Server) => {
    const customName = customNames[serverCustomNameKey(server)]
    setSaved((current) => {
      const existing = current.find((p) => matchesSavedProfile(p, server))
      if (existing) return current.filter((p) => p.id !== existing.id)
      const id = nextSavedID.current++
      const directory = server.info.find(([k]) => k === 'Folder')?.[1] ?? `~/Code/${server.name}`
      const command = server.info.find(([k]) => k === 'Command')?.[1] ?? 'npm run dev'
      const framework = server.info.find(([k]) => k === 'Framework')?.[1]
      return [...current, { id, name: customName ?? server.name, directory, port: server.port, command, framework }]
    })
  }, [customNames])
  const previous = useRef(section)

  useEffect(() => {
    if (previous.current === section) return
    setDirection(section > previous.current ? 1 : -1)
    previous.current = section
    setView(SECTION_VIEWS[section])
    setOpen(opensPopover(section))
    setSelected(suggested(allKnownServers, running, paused))
    // `running` and `paused` intentionally omitted: stopping a server shouldn't reset the view.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [section])

  const go = useCallback(
    (next: View, dir: number) => {
      setDirection(dir)
      if (next.name === 'cleanUp') setSelected(suggested(allKnownServers, running, paused))
      if (next.name === 'pauseMany') setSelected([])
      setView(next)
    },
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [running, paused, spawnedServers],
  )

  const stop = useCallback((selectedPorts: string[]) => {
    const ports = stoppedPorts(allKnownServers, selectedPorts)
    setRunning((current) => current.filter((port) => !ports.includes(port)))
    setSelected((current) => current.filter((port) => !ports.includes(port)))
    setPaused((current) => current.filter((port) => !ports.includes(port)))
    setDirection(-1)
    setView((current) => {
      if (current.name === 'detail' && ports.includes(current.port)) {
        return { name: 'list' }
      }
      return current
    })
  // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [spawnedServers])

  const restartAll = useCallback(() => {
    const all = SERVERS.map((s) => s.port)
    setSpawnedServers([])
    setRunning(all)
    setPaused([])
    setSelected(suggested(SERVERS, all))
  }, [])

  // Ports served by one process pause together, as they stop together.
  const togglePause = useCallback((port: string) => {
    const ports = stoppedPorts(allKnownServers, [port])
    setPaused((current) => (current.includes(port) ? current.filter((p) => !ports.includes(p)) : [...current, ...ports]))
  // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [spawnedServers])

  const pause = useCallback((ports: string[]) => {
    const all = stoppedPorts(allKnownServers, ports)
    setPaused((current) => [...current, ...all.filter((port) => !current.includes(port))])
  // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [spawnedServers])

  const resume = useCallback((port: string) => {
    const ports = stoppedPorts(allKnownServers, [port])
    setPaused((current) => current.filter((p) => !ports.includes(p)))
  // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [spawnedServers])

  const toggleSelected = useCallback((port: string) => {
    setSelected((current) => (current.includes(port) ? current.filter((p) => p !== port) : [...current, port]))
  }, [])

  // A detail view for a server that's been stopped falls back to the list.
  const shown: View = view.name === 'detail' && !running.includes(view.port) ? { name: 'list' } : view

  return {
    running: allKnownServers.filter((s) => running.includes(s.port)).map((s) => (paused.includes(s.port) ? pausedServer(s) : s)),
    view: shown,
    direction,
    open,
    setOpen,
    selected,
    sort,
    setSort,
    toggleSelected,
    go,
    stop,
    togglePause,
    pause,
    resume,
    restartAll,
    saved,
    startingSaved,
    addSaved,
    updateSaved,
    removeSaved,
    startSaved,
    stopSaved,
    toggleBookmark,
    customNameForServer,
    renameSavedForServer,
  }
}

export type Demo = ReturnType<typeof useDemo>

const useIsomorphicLayoutEffect = typeof window !== 'undefined' ? useLayoutEffect : useEffect

// Keeps the popover's height animating between views, the way a macOS popover resizes.
function Frame({ children, viewKey }: { children: ReactNode; viewKey: string }) {
  const innerRef = useRef<HTMLDivElement>(null)
  const [height, setHeight] = useState<number>()

  useIsomorphicLayoutEffect(() => {
    const inner = innerRef.current
    if (!inner) return
    const measure = () => setHeight(inner.offsetHeight)
    measure()
    const observer = new ResizeObserver(measure)
    observer.observe(inner)
    return () => observer.disconnect()
  }, [viewKey])

  return (
    <div className={styles.popover} style={{ height }}>
      <div ref={innerRef}>{children}</div>
    </div>
  )
}

// `language` shows the app's own translations, laid out right-to-left for Hebrew.
// `cloud` shows the Cloud strip above the footer, as the app does while sessions
// are moving to a cloud computer or working there.
export type CloudState = 'starting' | 'working'

export function AppPopover({ demo, language = 'en', cloud }: { demo: Demo; language?: AppLanguageCode; cloud?: CloudState }) {
  const { view, direction } = demo
  const l = localizer(language)
  const key =
    view.name === 'savedEditor'
      ? `savedEditor-${view.id ?? view.prefillPort ?? 'new'}`
      : view.name === 'detail'
      ? `detail-${view.port}`
      : demo.running.length
        ? 'list'
        : 'empty'

  let content: ReactNode
  if (view.name === 'detail') content = <DetailView demo={demo} server={demo.running.find((s) => s.port === view.port)!} l={l} />
  else if (view.name === 'savedEditor') {
    const existing = view.id !== undefined ? demo.saved.find((p) => p.id === view.id) : undefined
    const prefill = view.prefillPort ? SERVERS.find((s) => s.port === view.prefillPort) : undefined
    content = <SavedProfileEditor demo={demo} l={l} existing={existing} prefill={prefill} />
  } else content = <ListView demo={demo} l={l} cloud={cloud} />

  return (
    <Frame viewKey={key}>
      <div
        key={key}
        className={styles.view}
        style={{ ['--dir' as string]: direction }}
        lang={language}
        dir={l.rtl ? 'rtl' : 'ltr'}
      >
        {content}
      </div>
    </Frame>
  )
}

function Header({ title, onBack, backLabel }: { title: string; onBack?: () => void; backLabel?: string }) {
  return (
    <div className={styles.popTitleRow}>
      <span className={styles.popTitle}>{title}</span>
      {onBack && (
        <button type="button" className={styles.popBack} onClick={onBack} aria-label={backLabel}>
          <BackIcon />
        </button>
      )}
    </div>
  )
}

const AGENT_NAMES: Record<Agent, string> = { claude: 'Claude Code', codex: 'Codex' }

// DotGlyph.loading in DotGrid.swift, the same Flicker "Classic loading" frames, padded to Flicker's 7×7.
const LOADING_GRIDS = [
  ['.###.', '....#', '....#', '.....', '.....'],
  ['...#.', '....#', '....#', '....#', '...#.'],
  ['.....', '.....', '....#', '....#', '.###.'],
  ['.....', '.....', '#....', '#....', '.###.'],
  ['.#...', '#....', '#....', '#....', '.#...'],
  ['.###.', '#....', '#....', '.....', '.....'],
].map((rows) => {
  const padded = ['.......', ...rows.map((row) => `.${row}.`), '.......']
  return padded.flatMap((row) => row.split('').map((dot) => dot === '#'))
})

// The row's "agent is working" loader: DotSpinner at the agent icon's size.
function AgentWorking({ label }: { label: string }) {
  return (
    <span className={styles.agentWorking} title={label} aria-label={label} role="img">
      <FlickerSpinner grids={LOADING_GRIDS} variant="5x5" size={12} onColor="rgb(245 245 247 / 75%)" offColor="rgb(245 245 247 / 12%)" title={label} />
    </span>
  )
}

function AgentIcon({ agent }: { agent?: Agent }) {
  if (agent === 'claude') return <ClaudeIcon />
  if (agent === 'codex') return <CodexIcon />
  return null
}

// Brief confirmation on buttons that would open something outside the demo.
function useFlash() {
  const [flash, setFlash] = useState<string | null>(null)
  const timer = useRef<ReturnType<typeof setTimeout>>()
  useEffect(() => () => clearTimeout(timer.current), [])
  const trigger = useCallback((id: string) => {
    setFlash(id)
    clearTimeout(timer.current)
    timer.current = setTimeout(() => setFlash(null), 1400)
  }, [])
  return [flash, trigger] as const
}

// The app's Cloud strip (CloudViews.swift), with Vercel Sandbox as the provider.
function CloudStrip({ state }: { state: CloudState }) {
  const starting = state === 'starting'
  return (
    <div className={`${styles.popSection} ${styles.cloudStrip}`}>
      {starting ? (
        <FlickerSpinner grids={LOADING_GRIDS} variant="5x5" size={14} onColor="rgb(235 235 245 / 60%)" offColor="rgb(235 235 245 / 10%)" title="Starting" />
      ) : (
        <svg width="14" height="14" viewBox="0 0 14 14" aria-hidden>
          {['.....', '..##.', '.####', '#####', '.....'].flatMap((row, r) =>
            row.split('').map((dot, c) => <circle key={`${r}${c}`} cx={c * 2.8 + 1.4} cy={r * 2.8 + 1.4} r={0.95} fill="rgb(235 235 245 / 60%)" opacity={dot === '#' ? 1 : 0.14} />),
          )}
        </svg>
      )}
      <span className={styles.cloudStripText}>
        <span className={styles.popTitle}>{starting ? 'Starting Vercel Sandbox…' : 'Claude is working in Vercel Sandbox'}</span>
        <span className={styles.cloudStripDetail}>Sessions: 2 · what-the-port, design-system</span>
      </span>
      {!starting && <span className={styles.chip}>Bring back</span>}
    </div>
  )
}

function ListView({ demo, l, cloud }: { demo: Demo; l: Localizer; cloud?: CloudState }) {
  const [flash, trigger] = useFlash()
  const cleaning = demo.view.name === 'cleanUp'
  const pausing = demo.view.name === 'pauseMany'
  const selecting = cleaning || pausing
  const [focus, setFocus] = useState<string | null>(null)
  const [hoveredRow, setHoveredRow] = useState<string | null>(null)
  const [cpuAll, setCpuAll] = useState(false)
  const resources = serverResources(demo.running)
  const total = resources.memory
  const cpu = Math.round(resources.cpu / 8)
  const cleanUpCount = demo.running.filter((s) => s.cleanUp?.suggested).length
  // Protected servers can't be stopped from Clean up or paused in bulk, so they're hidden there, like the app.
  const pausable = demo.running.filter((s) => s.status !== 'paused' && !s.protected)
  const listed = pausing ? pausable : cleaning ? demo.running.filter((s) => !s.protected) : demo.running
  const sections = serverSections(sortServers(listed, demo.sort), demo.sort)
  const visible = sections.flatMap((section) => section.servers)
  const chosen = visible.filter((s) => demo.selected.includes(s.port))
  const freed = serverResources(chosen).memory
  const focusedServer = demo.running.find((s) => s.port === focus)
  const focusedApp = OTHER_APPS.find((app) => app.id === focus)
  const focusedMemory = focusedServer?.memory ?? focusedApp?.memory
  const [value, unit] = (
    focusedServer ? formatMemory(focusedServer.memory) : formatTotal(focusedMemory ?? (selecting ? freed : total))
  ).split(' ')
  const activePort = focus ?? hoveredRow
  const activate = (port: string) => {
    if (selecting) demo.toggleSelected(port)
    else {
      setFocus(null)
      demo.go({ name: 'detail', port }, 1)
    }
  }

  return (
    <>
      <div className={styles.popHead}>
        <Header
          title={
            focusedServer
              ? `${focusedServer.name} :${focusedServer.port}`
              : (focusedApp?.id === 'rest' ? l.text('Everything else') : (focusedApp?.name ?? l.text(cleaning ? 'Clean up' : pausing ? 'Pause multiple' : 'Servers')))
          }
        />
        <div className={styles.popDisplay}>
          <span className={styles.popBig}>{value}</span>
          <span className={styles.popUnit}>{unit}</span>
          <span className={styles.summaryDetail}>
            {focusedMemory !== undefined ? (
              <span className={focusedApp?.id === 'rest' ? styles.t2 : styles.mono}>
                {focusedApp?.id === 'rest'
                  ? l.text('System and smaller apps')
                  : focusedServer
                    ? l.format('%@ of RAM · CPU %@', ramShare(focusedMemory), `${focusedServer.cpu}%`)
                    : l.format('%@ of RAM', ramShare(focusedMemory))}
              </span>
            ) : pausing ? (
              chosen.length ? (
                <span className={styles.mono}>{l.format('%@ of RAM · CPU %@', ramShare(freed), `${serverResources(chosen).cpu}%`)}</span>
              ) : (
                <span className={styles.t2}>{l.text('Pick servers to pause')}</span>
              )
            ) : cleaning ? (
              <span className={styles.t2}>
                {chosen.length ? l.format('freed by stopping %d', chosen.length) : l.text('Pick servers to stop')}
              </span>
            ) : (
              <button
                type="button"
                className={styles.cpuToggle}
                onClick={() => setCpuAll((v) => !v)}
                title={l.text(
                  cpuAll ? 'Whole Mac. Click for servers only.' : 'Dev servers, as a share of the whole Mac. Click for all.',
                )}
              >
                <span className={styles.t3}>{l.text(cpuAll ? 'CPU (all)' : 'CPU (servers)')}</span>
                <span className={`${styles.mono} ${styles.t2}`}>{cpuAll ? cpu + 18 : cpu}%</span>
              </button>
            )}
          </span>
        </div>
        <div className={styles.shareBar} aria-label="Mac memory usage">
          {visible.map((s) => (
            <button
              key={s.port}
              type="button"
              className={styles.memorySegment}
              style={{ flexGrow: resources.memoryByPort.get(s.port) ?? 0, color: portColor(s.port) }}
              data-raised
              data-focused={activePort === s.port}
              data-dim={
                (activePort !== null && activePort !== s.port) ||
                (selecting && !demo.selected.includes(s.port) && activePort !== s.port)
              }
              aria-label={`${s.name} :${s.port} · ${formatMemory(s.memory)}`}
              aria-pressed={selecting ? demo.selected.includes(s.port) : undefined}
              onMouseEnter={() => setFocus(s.port)}
              onMouseLeave={() => setFocus(null)}
              onFocus={() => setFocus(s.port)}
              onBlur={() => setFocus(null)}
              onClick={() => activate(s.port)}
            />
          ))}
          {OTHER_APPS.map((app) => (
            <span
              key={app.id}
              className={styles.memorySegment}
              style={{ flexGrow: app.memory }}
              tabIndex={0}
              role="img"
              aria-label={app.id === 'rest' ? l.format('Everything else · %@', formatMemory(app.memory)) : `${app.name} · ${formatMemory(app.memory)}`}
              data-focused={focus === app.id}
              onMouseEnter={() => setFocus(app.id)}
              onMouseLeave={() => setFocus(null)}
              onFocus={() => setFocus(app.id)}
              onBlur={() => setFocus(null)}
            />
          ))}
          <span
            className={styles.freeMemory}
            style={{ flexGrow: SYSTEM_MEMORY - total - OTHER_MEMORY }}
            title={l.format('Free · %@', formatMemory(SYSTEM_MEMORY - total - OTHER_MEMORY))}
          />
        </div>
        <div className={styles.memoryLegend}>
          <span>
            <i data-servers />
            {l.text('Servers')} <b>{formatTotal(total)}</b>
          </span>
          <span>
            <i />
            {l.text('Other apps')} <b>{formatTotal(OTHER_MEMORY)}</b>
          </span>
          <span>
            <i data-free />
            {l.text('Free')} <b>{l.format('%@ of %@', formatTotal(SYSTEM_MEMORY - total - OTHER_MEMORY).split(' ')[0], '16 GB')}</b>
          </span>
        </div>
      </div>

      {visible.length > 0 && (
        <div className={styles.sortDivider}>
          <i />
          <label className={styles.sortMenu} title={l.text('Sort servers')}>
            {l.text(SERVER_SORTS.find(([id]) => id === demo.sort)![1])}
            <Chevron direction="down" />
            <select aria-label={l.text('Sort servers')} value={demo.sort} onChange={(e) => demo.setSort(e.target.value as ServerSort)}>
              {SERVER_SORTS.map(([id, label]) => (
                <option key={id} value={id}>
                  {l.text(label)}
                </option>
              ))}
            </select>
          </label>
          <i />
        </div>
      )}

      <div className={`${styles.popSection} ${styles.rowList}`} data-has-saved={!selecting && demo.saved.some((p) => !demo.running.some((s) => matchesSavedProfile(p, s)))}>
        {!demo.running.length && (
          <div className={styles.emptyState}>
            <DotGrid size={48} />
            <span className={styles.t2}>{l.text('Nothing listening')}</span>
            <span className={`${styles.caption} ${styles.t3}`}>
              {l.format('Dev servers on ports %d–%d show up here.', 3000, 65535)}
            </span>
          </div>
        )}
        {sections.map((section) => (
          <Fragment key={section.id}>
            {section.title && (
              <div className={styles.serverGroup}>
                <span className={styles.serverGroupTitle}>{section.title}</span>
                <span className={styles.serverGroupDetail}>{section.detail}</span>
                {!selecting && (
                  <button
                    type="button"
                    className={styles.rowAction}
                    aria-label={l.text('Stop all')}
                    title={l.text('Stop all')}
                    onClick={() => demo.stop(section.servers.map((s) => s.port))}
                  >
                    <svg width="12" height="12" viewBox="0 0 12 12" aria-hidden>
                      <rect x="2.5" y="2.5" width="7" height="7" rx="1.5" fill="rgb(245 245 247 / 80%)" />
                    </svg>
                  </button>
                )}
                <span className={styles.serverGroupMemory}>{formatMemory(serverResources(section.servers).memory)}</span>
              </div>
            )}
            {section.servers.map((s) => (
              <div
                key={s.port}
                role="button"
                tabIndex={0}
                className={styles.serverRow}
                data-interactive
                data-dim={s.status === 'idle' || (s.status === 'paused' && hoveredRow !== s.port) || (focus !== null && focus !== s.port)}
                data-focused={focus === s.port}
                data-cleaning={selecting}
                aria-pressed={selecting ? demo.selected.includes(s.port) : undefined}
                aria-label={`${selecting ? 'Select' : 'View'} ${shortBranch(s.branch)} on port ${s.port}`}
                onMouseEnter={() => setHoveredRow(s.port)}
                onMouseLeave={() => setHoveredRow(null)}
                onClick={() => activate(s.port)}
                onKeyDown={(e) => {
                  if (e.target === e.currentTarget && (e.key === 'Enter' || e.key === ' ')) {
                    e.preventDefault()
                    activate(s.port)
                  }
                }}
              >
                {selecting && (
                  <span className={styles.checkbox} data-checked={demo.selected.includes(s.port)} aria-hidden>
                    <svg width="10" height="10" viewBox="0 0 10 10">
                      <path
                        d="M2 5.2 4.1 7.3 8 2.8"
                        fill="none"
                        stroke="#0B0D12"
                        strokeWidth="1.6"
                        strokeLinecap="round"
                        strokeLinejoin="round"
                      />
                    </svg>
                  </span>
                )}
                <span className={`${styles.portLabel} ${s.working ? styles.shimmer : ''}`}>
                  <Colon state={s.status} color={portColor(s.port)} />
                  <span className={styles.rowPort} style={{ color: portColor(s.port) }}>
                    {s.port}
                  </span>
                </span>
                <span className={styles.rowMain}>
                  <span className={styles.rowTop}>
                    <span className={styles.rowName} title={s.branch}>
                      {demo.customNameForServer(s) ?? shortBranch(s.branch).replaceAll('-', ' ')}
                    </span>
                    {!s.container && demo.saved.some((p) => matchesSavedProfile(p, s)) && (
                      <BookmarkMark filled size={9} title={l.text('Saved')} />
                    )}
                  </span>
                  <span className={styles.rowSub} style={{ color: s.context.tone === 'amber' ? AMBER : '#EBEBF599' }}>
                    {!cleaning && s.working && s.context.agent && (
                      <AgentWorking label={l.format('%@ is working', AGENT_NAMES[s.context.agent])} />
                    )}
                    {cleaning && s.cleanUp ? REASON_ICONS[s.cleanUp.reason] : s.container ? <ServiceIcon service={s.container.service} color={s.context.tone === 'amber' ? AMBER : undefined} /> : <AgentIcon agent={s.context.agent} />}
                    <span className={styles.ellipsis}>
                      {flash === s.port
                        ? `Opened localhost:${s.port}`
                        : cleaning && s.cleanUp
                          ? s.lines(l).note
                          : s.lines(l).context}
                    </span>
                  </span>
                </span>
                <svg className={styles.rowSpark} width="40" height="18" viewBox="0 0 44 18" aria-hidden>
                  <path
                    d={s.spark}
                    fill="none"
                    stroke={s.status === 'amber' ? AMBER : `rgb(245 245 247 / ${s.status === 'idle' ? 50 : 70}%)`}
                    strokeWidth={s.status === 'amber' ? 1.5 : 1.25}
                    strokeLinecap="round"
                    strokeLinejoin="round"
                    strokeDasharray={s.status === 'idle' ? '2 3' : undefined}
                  />
                </svg>
                {!selecting && (
                  <span className={styles.rowActions}>
                    <button
                      type="button"
                      className={styles.rowAction}
                      aria-label={l.text('Open in browser')}
                      onClick={(e) => {
                        e.stopPropagation()
                        trigger(s.port)
                      }}
                    >
                      <OpenIcon />
                    </button>
                    <button
                      type="button"
                      className={styles.rowAction}
                      aria-label={l.text(s.status === 'paused' ? 'Resume' : 'Pause')}
                      title={l.text(s.status === 'paused' ? 'Resume' : 'Pause')}
                      onClick={(e) => {
                        e.stopPropagation()
                        demo.togglePause(s.port)
                      }}
                    >
                      {s.status === 'paused' ? <PlayIcon color="rgb(245 245 247 / 80%)" /> : <PauseIcon color="rgb(245 245 247 / 80%)" />}
                    </button>
                    <button
                      type="button"
                      className={styles.rowAction}
                      aria-label={l.text('Stop')}
                      onClick={(e) => {
                        e.stopPropagation()
                        demo.stop([s.port])
                      }}
                    >
                      <svg width="12" height="12" viewBox="0 0 12 12" aria-hidden>
                        <rect x="2.5" y="2.5" width="7" height="7" rx="1.5" fill="rgb(245 245 247 / 80%)" />
                      </svg>
                    </button>
                  </span>
                )}
                <span className={styles.rowMemory} style={{ color: s.status === 'amber' ? AMBER : undefined }}>
                  {formatMemory(s.memory)}
                </span>
              </div>
            ))}
          </Fragment>
        ))}
      </div>

      {!selecting && <SavedProfiles demo={demo} l={l} />}

      {!demo.running.length ? (
        <div className={`${styles.popSection} ${styles.actions}`}>
          <button type="button" className={styles.primaryAction} onClick={demo.restartAll}>
            Start the demo servers again
          </button>
        </div>
      ) : pausing ? (
        <div className={`${styles.popSection} ${styles.actions}`}>
          <button type="button" className={styles.secondaryAction} onClick={() => demo.go({ name: 'list' }, -1)}>
            {l.text('Cancel')}
          </button>
          <button
            type="button"
            className={styles.primaryAction}
            disabled={!chosen.length}
            onClick={() => {
              demo.pause(chosen.map((s) => s.port))
              demo.go({ name: 'list' }, -1)
            }}
          >
            {chosen.length ? l.format('Pause %d %@', chosen.length, l.counted('server', 'servers', chosen.length)) : l.text('Pause servers')}
          </button>
        </div>
      ) : cleaning ? (
        <div className={`${styles.popSection} ${styles.actions}`}>
          <button type="button" className={styles.secondaryAction} onClick={() => demo.go({ name: 'list' }, -1)}>
            {l.text('Cancel')}
          </button>
          <button
            type="button"
            className={`${styles.primaryAction} ${styles.destructive}`}
            disabled={!chosen.length}
            onClick={() => {
              demo.stop(chosen.map((s) => s.port))
              demo.go({ name: 'list' }, -1)
            }}
          >
            {chosen.length
              ? l.format('Stop %d %@ · free %@', chosen.length, l.counted('server', 'servers', chosen.length), formatMemory(freed))
              : l.text('Stop servers')}
          </button>
        </div>
      ) : (
        <>
        {cloud && <CloudStrip state={cloud} />}
        <div className={`${styles.popSection} ${styles.popFooter}`}>
          <span className={styles.footerActions}>
            <button type="button" className={styles.chip} onClick={() => demo.go({ name: 'cleanUp' }, 1)}>
              <svg width="14" height="14" viewBox="0 0 14 14" aria-hidden>
                <path
                  d="M8.5 1.5 6 7M3 8.5h7l.8 4H2.2L3 8.5Z"
                  fill="none"
                  stroke="#F5F5F7"
                  strokeWidth="1.3"
                  strokeLinecap="round"
                  strokeLinejoin="round"
                />
                <path d="M5 10.5v2M7.5 10.5v2" fill="none" stroke="#F5F5F7" strokeWidth="1.1" strokeLinecap="round" />
              </svg>
              <span className={styles.popTitle}>{l.text('Clean up')}</span>
              {cleanUpCount > 0 && <span className={styles.chipCount}>{cleanUpCount}</span>}
            </button>
            <button type="button" className={styles.chip} disabled={!pausable.length} onClick={() => demo.go({ name: 'pauseMany' }, 1)}>
              <PauseIcon />
              <span className={styles.popTitle}>{l.text('Pause multiple')}</span>
            </button>
          </span>
          <svg width="16" height="16" viewBox="0 0 24 24" aria-hidden>
            <path
              d="M12.22 2h-.44a2 2 0 0 0-2 2v.18a2 2 0 0 1-1 1.73l-.43.25a2 2 0 0 1-2 0l-.15-.08a2 2 0 0 0-2.73.73l-.22.38a2 2 0 0 0 .73 2.73l.15.1a2 2 0 0 1 1 1.72v.51a2 2 0 0 1-1 1.74l-.15.09a2 2 0 0 0-.73 2.73l.22.38a2 2 0 0 0 2.73.73l.15-.08a2 2 0 0 1 2 0l.43.25a2 2 0 0 1 1 1.73V20a2 2 0 0 0 2 2h.44a2 2 0 0 0 2-2v-.18a2 2 0 0 1 1-1.73l.43-.25a2 2 0 0 1 2 0l.15.08a2 2 0 0 0 2.73-.73l.22-.39a2 2 0 0 0-.73-2.73l-.15-.08a2 2 0 0 1-1-1.74v-.5a2 2 0 0 1 1-1.74l.15-.09a2 2 0 0 0 .73-2.73l-.22-.38a2 2 0 0 0-2.73-.73l-.15.08a2 2 0 0 1-2 0l-.43-.25a2 2 0 0 1-1-1.73V4a2 2 0 0 0-2-2z"
              fill="none"
              stroke="rgb(235 235 245 / 70%)"
              strokeWidth="1.9"
              strokeLinecap="round"
              strokeLinejoin="round"
            />
            <circle cx="12" cy="12" r="3" fill="none" stroke="rgb(235 235 245 / 70%)" strokeWidth="1.9" />
          </svg>
        </div>
        </>
      )}
    </>
  )
}

function DetailView({ demo, server, l }: { demo: Demo; server: Server; l: Localizer }) {
  const [moreInfo, setMoreInfo] = useState(false)
  const [processesOpen, setProcessesOpen] = useState(false)
  const [restarting, setRestarting] = useState(false)
  const [restarted, setRestarted] = useState(false)
  const [flash, trigger] = useFlash()
  const [hover, setHover] = useState<number | null>(null)
  const isPaused = server.status === 'paused'
  const worktreeDeleted = SERVERS.find((s) => s.port === server.port)?.status === 'idle'
  const memory = memoryChart(server)
  const bars = cpuBars(server)
  const sample = hover === null ? null : memory.points[Math.round(hover * (memory.points.length - 1))]
  const cpuSample = hover === null ? server.cpu : bars[Math.round(hover * (bars.length - 1))]
  const timestamp =
    hover === null
      ? null
      : `13:${String(14 + Math.floor(hover * 10)).padStart(2, '0')}:${String(Math.floor(hover * 600) % 60).padStart(2, '0')}`
  const chartHover = (event: React.MouseEvent<SVGSVGElement>) => {
    const bounds = event.currentTarget.getBoundingClientRect()
    setHover(Math.max(0, Math.min(1, (event.clientX - bounds.left) / bounds.width)))
  }

  useEffect(() => {
    if (!restarting) return
    const timer = setTimeout(() => {
      setRestarting(false)
      setRestarted(true)
    }, 900)
    return () => clearTimeout(timer)
  }, [restarting])

  const shownInfo: [string, ReactNode][] = server.container
    ? [
        [
          'Container',
          <span key="container" className={styles.infoValue}>
            {server.container ? <ServiceIcon service={server.container.service} /> : <ContainerIcon />}
            <span className={`${styles.ellipsis} ${styles.t1}`}>
              {server.container.runtime} · {server.name}
            </span>
          </span>,
        ],
        ['Branch', server.container.branch],
      ]
    : server.session
    ? [
        [
          'Session',
          <span key="session" className={styles.infoValue}>
            {server.working && <AgentWorking label={l.format('%@ is working', AGENT_NAMES[server.session.agent])} />}
            <AgentIcon agent={server.session.agent} />
            <span className={`${styles.ellipsis} ${styles.t1}`}>{server.session.title}</span>
            <span style={{ flexGrow: 1 }} />
            <OpenIcon color="rgb(235 235 245 / 60%)" />
          </span>,
        ],
        ['Branch', server.branch],
      ]
    : [
        ['Branch', server.branch],
        ['Folder', server.info[0][1]],
      ]
  const hiddenInfo: [string, string][] = server.info
    .filter(([label]) => !(label === 'Folder' && !server.session && !server.container) && label !== 'PID' && label !== 'Git')
  if (server.session) hiddenInfo.push(['Session ID', server.session.id])

  const savedMatch = !server.container ? demo.saved.find((p) => matchesSavedProfile(p, server)) : undefined
  const headerTitle = demo.customNameForServer(server) ?? server.name
  const [editingTitle, setEditingTitle] = useState(false)
  const [titleDraft, setTitleDraft] = useState(headerTitle)

  return (
    <>
      <div className={styles.popHead}>
        {editingTitle ? (
          <form
            className={styles.popTitleRow}
            onSubmit={(e) => {
              e.preventDefault()
              demo.renameSavedForServer(server, titleDraft)
              setEditingTitle(false)
            }}
          >
            <input
              autoFocus
              className={styles.inlineTitleInput}
              aria-label={l.text('Name')}
              value={titleDraft}
              onChange={(e) => setTitleDraft(e.target.value)}
              onBlur={() => setEditingTitle(false)}
              onKeyDown={(e) => {
                if (e.key === 'Escape') setEditingTitle(false)
              }}
            />
            <button type="button" className={styles.popBack} onClick={() => setEditingTitle(false)} aria-label={l.text('Back')}>
              <BackIcon />
            </button>
          </form>
        ) : (
          <div className={styles.popTitleRow}>
            {!server.container ? (
              <button
                type="button"
                className={styles.editableTitleBtn}
                title={l.text('Rename')}
                onClick={() => {
                  setTitleDraft(headerTitle)
                  setEditingTitle(true)
                }}
              >
                <span className={styles.popTitle}>{headerTitle}</span>
                <svg className={styles.titlePencil} width="11" height="11" viewBox="0 0 16 16" aria-hidden>
                  <path d="m3 10 7-7 3 3-7 7-4 1 1-4Z M9 4l3 3" fill="none" stroke="currentColor" strokeWidth="1.4" strokeLinejoin="round" />
                </svg>
              </button>
            ) : (
              <span className={styles.popTitle}>{headerTitle}</span>
            )}
            <button type="button" className={styles.popBack} onClick={() => demo.go({ name: 'list' }, -1)} aria-label={l.text('Back')}>
              <BackIcon />
            </button>
          </div>
        )}
        <div className={styles.popDisplay} style={{ justifyContent: 'space-between' }}>
          <span className={`${styles.popDisplay} ${server.working ? styles.shimmer : ''}`} dir="ltr">
            <Colon state={server.status} color={portColor(server.port)} dot={6} gap={6} />
            <span className={styles.popBig} style={{ color: portColor(server.port) }}>
              {server.port}
            </span>
          </span>
          <span className={styles.popDisplay} style={{ gap: 10, minWidth: 0 }}>
            <span className={`${styles.t3} ${styles.ellipsis}`}>
              {restarting
                ? l.text('Restarting…')
                : isPaused
                  ? l.text('Paused')
                  : restarted
                    ? l.format('Running for %@', l.duration(0))
                    : l.format('Running for %@', server.lines(l).running)}
            </span>
            <span className={styles.popDisplay}>
              {!server.container && (
                <button
                  type="button"
                  className={styles.control}
                  aria-label={l.text(demo.saved.some((p) => matchesSavedProfile(p, server)) ? 'Remove from saved servers' : 'Save server')}
                  title={l.text(demo.saved.some((p) => matchesSavedProfile(p, server)) ? 'Remove from saved servers' : 'Save server')}
                  onClick={() => demo.toggleBookmark(server)}
                >
                  <BookmarkMark filled={demo.saved.some((p) => matchesSavedProfile(p, server))} size={12} />
                </button>
              )}
              <button
                type="button"
                className={styles.control}
                aria-label="Restart"
                disabled={worktreeDeleted || restarting}
                title={
                  worktreeDeleted
                    ? 'Working directory no longer exists'
                    : l.text(server.container ? 'Restart container' : 'Restart with the same command')
                }
                data-spinning={restarting}
                onClick={() => {
                  demo.resume(server.port)
                  setRestarting(true)
                }}
              >
                <svg width="13" height="13" viewBox="0 0 14 14" aria-hidden>
                  <path
                    d="M11.5 7a4.5 4.5 0 1 1-1.3-3.2"
                    fill="none"
                    stroke="#F5F5F7"
                    strokeWidth="1.4"
                    strokeLinecap="round"
                  />
                  <path
                    d="M10.6 1.6v2.6H8"
                    fill="none"
                    stroke="#F5F5F7"
                    strokeWidth="1.4"
                    strokeLinecap="round"
                    strokeLinejoin="round"
                  />
                </svg>
              </button>
              <button
                type="button"
                className={styles.control}
                aria-label={l.text(isPaused ? 'Resume' : 'Pause')}
                title={l.text(isPaused ? 'Resume' : 'Pause')}
                onClick={() => demo.togglePause(server.port)}
              >
                {isPaused ? <PlayIcon /> : <PauseIcon />}
              </button>
              <button
                type="button"
                className={`${styles.control} ${styles.controlStop}`}
                aria-label={l.text('Stop')}
                onClick={() => demo.stop([server.port])}
              >
                <svg width="11" height="11" viewBox="0 0 12 12" aria-hidden>
                  <rect x="2" y="2" width="8" height="8" rx="1.8" fill="#FF6961" />
                </svg>
              </button>
            </span>
          </span>
        </div>
      </div>

      <div className={`${styles.popSection} ${styles.infoList}`}>
        {shownInfo.map(([label, value]) => (
          <div key={label} className={styles.infoRow}>
            <span className={styles.infoLabel}>
              {INFO_ICONS[label]}
              <span>{l.text(label)}</span>
            </span>
            {typeof value === 'string' ? <span className={`${styles.ellipsis} ${styles.t1}`}>{value}</span> : value}
          </div>
        ))}
        <div className={styles.collapsible} data-open={moreInfo}>
          <div>
            {hiddenInfo.map(([label, value]) => (
              <div key={label} className={styles.infoRow}>
                <span className={styles.infoLabel}>
                  {INFO_ICONS[label]}
                  <span>{l.text(label)}</span>
                </span>
                <span
                  className={`${styles.ellipsis} ${label === 'PID' || label === 'Command' ? styles.mono : ''} ${styles.t1}`}
                >
                  {value}
                </span>
              </div>
            ))}
          </div>
        </div>
        <div className={styles.infoRow}>
          <span className={styles.infoLabel} />
          <button type="button" className={styles.infoMore} onClick={() => setMoreInfo((v) => !v)} data-open={moreInfo}>
            {moreInfo ? l.text('Less') : l.format('%d more', hiddenInfo.length)} <Chevron direction="down" />
          </button>
        </div>
      </div>

      <div className={`${styles.popSection} ${styles.chart}`}>
        <div className={styles.chartHead}>
          <span className={styles.chartTitle}>
            <span className={styles.t2}>{l.text('Memory')}</span>
            <span className={styles.mono} style={{ fontWeight: 500 }}>
              {formatMemory(sample?.memory ?? server.memory)}
            </span>
          </span>
          <span className={`${styles.mono} ${styles.caption} ${styles.t3}`}>{timestamp ?? l.text('10 min')}</span>
        </div>
        <div className={styles.plot}>
          <span className={styles.axis} style={{ height: 56, position: 'relative' }}>
            <span style={{ position: 'absolute', top: memory.limit - 7, color: '#FFB224D9' }}>2 GB</span>
            <span style={{ position: 'absolute', bottom: -6 }}>0</span>
          </span>
          <svg
            width="328"
            height="56"
            viewBox="0 0 328 56"
            role="img"
            aria-label="Memory over the last ten minutes"
            style={{ flexShrink: 0 }}
            onMouseMove={chartHover}
            onMouseLeave={() => setHover(null)}
          >
            <path d="M0.5 0 V56 M0 55.5 H328" fill="none" stroke="rgb(255 255 255 / 14%)" />
            <path d={`M0 ${memory.limit} H328`} fill="none" stroke="rgb(255 178 36 / 55%)" strokeDasharray="3 3" />
            <path
              className={styles.chartLine}
              d={memory.line}
              fill="none"
              stroke="rgb(245 245 247 / 90%)"
              strokeWidth="1.5"
              strokeLinecap="round"
              strokeLinejoin="round"
              pathLength={1}
            />
            {sample && <path d={`M${sample.x} 0 V56`} stroke="#F5F5F740" />}
            <circle cx={sample?.x ?? 327} cy={sample?.y ?? memory.end} r="3" fill="#F5F5F7" />
          </svg>
        </div>
      </div>

      <div className={styles.chart} style={{ paddingTop: 0 }}>
        <div className={styles.chartHead}>
          <span className={styles.chartTitle}>
            <span className={styles.t2}>CPU</span>
            <span className={styles.mono} style={{ fontWeight: 500 }}>
              {Math.round(cpuSample)}%
            </span>
          </span>
          {timestamp && <span className={`${styles.mono} ${styles.caption} ${styles.t3}`}>{timestamp}</span>}
        </div>
        <div className={styles.plot}>
          <span className={styles.axis} style={{ height: 56 }}>
            <span style={{ marginTop: -6 }}>100%</span>
            <span style={{ marginBottom: -6 }}>0</span>
          </span>
          <svg
            width="328"
            height="56"
            viewBox="0 0 328 56"
            role="img"
            aria-label="CPU over the last ten minutes"
            style={{ flexShrink: 0 }}
            onMouseMove={chartHover}
            onMouseLeave={() => setHover(null)}
          >
            <path d="M0.5 0 V56 M0 55.5 H328" fill="none" stroke="rgb(255 255 255 / 14%)" />
            {bars.map((cpu, i) => (
              <rect
                key={i}
                className={styles.cpuBar}
                style={{ animationDelay: `${i * 6}ms` }}
                x={0.5 + i * 5.4627}
                y={56 - Math.max(0.6, cpu * 0.56)}
                width="3"
                height={Math.max(0.6, cpu * 0.56)}
                rx="1"
                fill={i === Math.round((hover ?? 1) * (bars.length - 1)) ? '#F5F5F7D9' : '#F5F5F752'}
              />
            ))}
            {hover !== null && <path d={`M${hover * 328} 0 V56`} stroke="#F5F5F740" />}
          </svg>
        </div>
      </div>

      {server.container ? (
        // A container's processes run inside the runtime's VM, so the app shows the container instead.
        <div className={styles.popSection}>
          <div className={styles.processes}>
            <span className={styles.t2}>{l.text('Container')}</span>
            <span className={`${styles.mono} ${styles.t2}`}>
              {server.container.id} · {formatMemory(server.memory)}
            </span>
          </div>
        </div>
      ) : (
        <div className={styles.popSection}>
          <button
            type="button"
            className={styles.processes}
            onClick={() => setProcessesOpen((v) => !v)}
            aria-expanded={processesOpen}
            data-open={processesOpen}
          >
            <span className={styles.popDisplay} style={{ gap: 4 }}>
              <span className={styles.t2}>{l.text('Processes')}</span>
              <span className={styles.processesChevron}>
                <Chevron direction="right" />
              </span>
            </span>
            <span className={styles.popDisplay} style={{ gap: 8 }}>
              <span className={`${styles.mono} ${styles.t3}`}>{server.processes.length} ·</span>
              <span className={`${styles.mono} ${styles.t2}`}>{formatMemory(server.memory)}</span>
            </span>
          </button>
          <div className={styles.collapsible} data-open={processesOpen}>
            <div>
              <div className={styles.processList}>
                {server.processes.map((p, index) => {
                  const share = Math.min(Math.max(p.memory / Math.max(server.memory, 1), 0), 1)
                  const pct = Math.round(share * 100)
                  const isMain = share >= 0.5 || (server.processes.length === 1 && index === 0)
                  return (
                    <div key={p.pid} className={styles.processRow} title={`${p.command} · PID ${p.pid} · ${formatMemory(p.memory)}`}>
                      <span className={`${styles.mono} ${styles.ellipsis} ${isMain ? styles.t1 : styles.t2}`}>
                        {index ? '└ ' : ''}
                        {p.command}
                      </span>
                      <span className={`${styles.mono} ${styles.caption} ${styles.t3}`} style={{ width: 30, textAlign: 'end', flexShrink: 0 }}>
                        {pct < 1 && p.memory > 0 ? '<1%' : `${pct}%`}
                      </span>
                      <span className={styles.processBar}>
                        <i style={{ width: `${Math.max(share * 100, 5)}%`, background: isMain ? portColor(server.port) : undefined }} />
                      </span>
                      <span className={`${styles.mono} ${isMain ? styles.t1 : styles.t2}`} style={{ width: 62, textAlign: 'end', flexShrink: 0 }}>
                        {formatMemory(p.memory)}
                      </span>
                    </div>
                  )
                })}
              </div>
            </div>
          </div>
        </div>
      )}

      <div className={`${styles.popSection} ${styles.actions}`}>
        <button type="button" className={styles.primaryAction} onClick={() => trigger('open')}>
          {flash === 'open' ? 'Opened in your browser' : l.format('Open localhost:%@', server.port)}
        </button>
        {!server.container && (
          <button type="button" className={styles.secondaryAction} onClick={() => trigger('preview')}>
            <VercelIcon fill="rgb(235 235 245 / 75%)" width={11} height={10} />
            {flash === 'preview' ? 'Opened' : l.text('Preview')}
          </button>
        )}
        <button type="button" className={styles.moreAction} aria-label="More">
          <span />
          <span />
          <span />
        </button>
      </div>
    </>
  )
}

const REASON_ICONS = {
  deleted: (
    <svg width="11" height="11" viewBox="0 0 12 12" aria-hidden>
      <path
        d="M1.5 3.5c0-.6.4-1 1-1h2.3l1 1.2h3.7c.6 0 1 .4 1 1V9c0 .6-.4 1-1 1h-7c-.6 0-1-.4-1-1V3.5Z"
        fill="none"
        stroke="rgb(235 235 245 / 60%)"
        strokeWidth="1.1"
      />
      <path d="M4.5 6.2h3" fill="none" stroke="rgb(235 235 245 / 60%)" strokeWidth="1.1" strokeLinecap="round" />
    </svg>
  ),
  idle: (
    <svg width="11" height="11" viewBox="0 0 12 12" aria-hidden>
      <circle cx="6" cy="6" r="4.5" fill="none" stroke="rgb(235 235 245 / 60%)" strokeWidth="1.1" />
      <path d="M6 3.6V6l1.6 1" fill="none" stroke="rgb(235 235 245 / 60%)" strokeWidth="1.1" strokeLinecap="round" />
    </svg>
  ),
  leaking: (
    <svg width="11" height="11" viewBox="0 0 12 12" aria-hidden>
      <path
        d="M1.5 9 4.5 6l2 2 4-4.5M7.5 3.5h3v3"
        fill="none"
        stroke={AMBER}
        strokeWidth="1.2"
        strokeLinecap="round"
        strokeLinejoin="round"
      />
    </svg>
  ),
}


const INFO_ICONS: Record<string, ReactNode> = {
  Branch: (
    <svg width="10" height="10" viewBox="0 0 12 12" aria-hidden>
      <circle cx="3.5" cy="2.5" r="1.3" fill="none" stroke="currentColor" strokeWidth="1.2" />
      <circle cx="3.5" cy="9.5" r="1.3" fill="none" stroke="currentColor" strokeWidth="1.2" />
      <circle cx="8.5" cy="4.5" r="1.3" fill="none" stroke="currentColor" strokeWidth="1.2" />
      <path d="M3.5 3.8v4.4M3.5 8.2c0-2 5-1.4 5-2.4" fill="none" stroke="currentColor" strokeWidth="1.2" strokeLinecap="round" />
    </svg>
  ),
  Folder: (
    <svg width="10" height="10" viewBox="0 0 12 12" aria-hidden>
      <path d="M1.5 3.2c0-.5.4-.9.9-.9h2.2l1 1h4c.5 0 .9.4.9.9v4.6c0 .5-.4.9-.9.9H2.4c-.5 0-.9-.4-.9-.9V3.2Z" fill="none" stroke="currentColor" strokeWidth="1.15" />
    </svg>
  ),
  Framework: (
    <svg width="10" height="10" viewBox="0 0 12 12" aria-hidden>
      <path d="M6 1.7 10.5 4 6 6.3 1.5 4 6 1.7ZM1.5 6.2 6 8.5l4.5-2.3M1.5 8.4 6 10.7l4.5-2.3" fill="none" stroke="currentColor" strokeWidth="1.1" strokeLinejoin="round" />
    </svg>
  ),
  Command: (
    <svg width="10" height="10" viewBox="0 0 12 12" aria-hidden>
      <rect x="1.5" y="2.2" width="9" height="7.6" rx="1.6" fill="none" stroke="currentColor" strokeWidth="1.15" />
      <path d="m3.5 5 1.5 1.1L3.5 7.2M6 7.4h2.5" fill="none" stroke="currentColor" strokeWidth="1.15" strokeLinecap="round" strokeLinejoin="round" />
    </svg>
  ),
  Started: (
    <svg width="10" height="10" viewBox="0 0 12 12" aria-hidden>
      <circle cx="6" cy="6" r="4.5" fill="none" stroke="currentColor" strokeWidth="1.15" />
      <path d="M6 3.5V6l1.7 1" fill="none" stroke="currentColor" strokeWidth="1.15" strokeLinecap="round" />
    </svg>
  ),
  Workspace: (
    <svg width="10" height="10" viewBox="0 0 12 12" aria-hidden>
      <rect x="1.5" y="2" width="9" height="8" rx="1.4" fill="none" stroke="currentColor" strokeWidth="1.15" />
      <path d="M5 2v8" fill="none" stroke="currentColor" strokeWidth="1.15" />
    </svg>
  ),
  Session: (
    <svg width="10" height="10" viewBox="0 0 12 12" aria-hidden>
      <path d="M6 1.5 7 4.7 10.5 6 7 7.3 6 10.5 5 7.3 1.5 6 5 4.7 6 1.5Z" fill="none" stroke="currentColor" strokeWidth="1.1" strokeLinejoin="round" />
    </svg>
  ),
  'Session ID': (
    <svg width="10" height="10" viewBox="0 0 12 12" aria-hidden>
      <path d="M4.2 2 3 10M9 2 7.8 10M2 4.5h8M1.5 7.5h8" fill="none" stroke="currentColor" strokeWidth="1.15" strokeLinecap="round" />
    </svg>
  ),
  Container: (
    <svg width="10" height="10" viewBox="0 0 12 12" aria-hidden>
      <path d="M6 1.6 10 3.8v4.4L6 10.4 2 8.2V3.8L6 1.6ZM2 3.8 6 6l4-2.2M6 6v4.4" fill="none" stroke="currentColor" strokeWidth="1.1" strokeLinejoin="round" />
    </svg>
  ),
  Image: (
    <svg width="10" height="10" viewBox="0 0 12 12" aria-hidden>
      <rect x="2" y="2" width="8" height="8" rx="1.5" fill="none" stroke="currentColor" strokeWidth="1.15" />
      <circle cx="6" cy="6" r="1.5" fill="none" stroke="currentColor" strokeWidth="1.15" />
    </svg>
  ),
  Address: (
    <svg width="10" height="10" viewBox="0 0 12 12" aria-hidden>
      <circle cx="6" cy="6" r="4.4" fill="none" stroke="currentColor" strokeWidth="1.15" />
      <path d="M1.8 6h8.4M6 1.6c1.5 1.2 1.5 7.6 0 8.8M6 1.6c-1.5 1.2-1.5 7.6 0 8.8" fill="none" stroke="currentColor" strokeWidth="1.05" />
    </svg>
  ),
}

function BookmarkMark({ filled, size = 11, title }: { filled?: boolean; size?: number; title?: string }) {
  return (
    <svg width={size} height={size} viewBox="0 0 12 12" aria-hidden={!title} role={title ? 'img' : undefined}>
      {title && <title>{title}</title>}
      <path
        d="M3 1.75h6c.41 0 .75.34.75.75v8l-3.75-2.4-3.75 2.4v-8c0-.41.34-.75.75-.75Z"
        fill={filled ? 'currentColor' : 'none'}
        stroke="currentColor"
        strokeWidth="1.2"
        strokeLinejoin="round"
      />
    </svg>
  )
}

const SAMPLE_PROJECTS: { directory: string; name: string; port: string; command: string; framework: string }[] = [
  { directory: '~/Projects/portfolio', name: 'portfolio', port: '4321', command: 'npm run dev', framework: 'Astro 5' },
  { directory: '~/Projects/billing-api', name: 'billing-api', port: '8080', command: 'uv run fastapi dev', framework: 'FastAPI' },
  { directory: '~/Sites/docs', name: 'docs', port: '5174', command: 'pnpm run dev', framework: 'Vite 6' },
]

function shortFolderPath(path: string) {
  const parts = path.split('/')
  if (parts.length <= 3) return path
  return `${parts[0]}/…/${parts.slice(-2).join('/')}`
}

// Recipes stay in this demo's React state; no commands or visitor files are accessed.
function SavedProfiles({ demo, l }: { demo: Demo; l: Localizer }) {
  const [flash, trigger] = useFlash()
  const inactive = demo.saved.filter((profile) => !demo.running.some((s) => matchesSavedProfile(profile, s)))
  const runningCount = demo.saved.length - inactive.length

  if (inactive.length === 0) {
    return (
      <section className={`${styles.popSection} ${styles.savedEmptyBar}`} aria-label={l.text('Saved servers')}>
        <span className={styles.savedEmptyLabel}>
          <BookmarkMark filled={runningCount > 0} size={10} />
          <span>{l.text('Saved servers')}</span>
          {runningCount > 0 && <span className={styles.t3}>· {l.format('%d running', runningCount)}</span>}
        </span>
        <button
          type="button"
          className={styles.savedAddBtn}
          aria-label={l.text('Add saved server')}
          title={l.text('Add saved server')}
          onClick={() => demo.go({ name: 'savedEditor' }, 1)}
        >
          <svg width="10" height="10" viewBox="0 0 10 10" aria-hidden>
            <path d="M5 1.5v7M1.5 5h7" stroke="currentColor" strokeWidth="1.4" strokeLinecap="round" />
          </svg>
        </button>
      </section>
    )
  }

  return (
    <section className={`${styles.popSection} ${styles.rowList}`} aria-label={l.text('Saved servers')}>
      <div className={styles.savedGroupHeader}>
        <span className={styles.serverGroupTitle}>{l.text('Saved servers')}</span>
        <span className={styles.serverGroupMemory}>{inactive.length}</span>
        {runningCount > 0 && <span className={`${styles.caption} ${styles.t3}`}>· {l.format('%d running', runningCount)}</span>}
        <span style={{ flex: 1 }} />
        <button
          type="button"
          className={styles.savedAddBtn}
          aria-label={l.text('Add saved server')}
          title={l.text('Add saved server')}
          onClick={() => demo.go({ name: 'savedEditor' }, 1)}
        >
          <svg width="10" height="10" viewBox="0 0 10 10" aria-hidden>
            <path d="M5 1.5v7M1.5 5h7" stroke="currentColor" strokeWidth="1.4" strokeLinecap="round" />
          </svg>
        </button>
      </div>
      <div className={styles.savedRows}>
        {inactive.map((profile) => {
          const live = demo.running.find((s) => matchesSavedProfile(profile, s))
          const isRunning = Boolean(live)
          const isStarting = demo.startingSaved.includes(profile.id)
          const color = isRunning ? portColor(profile.port) : 'rgb(235 235 245 / 40%)'

          return (
            <div
              key={profile.id}
              role="button"
              tabIndex={0}
              className={`${styles.serverRow} ${styles.savedServerRow}`}
              data-interactive
              data-stopped={!isRunning && !isStarting}
              onClick={() => {
                if (live) demo.go({ name: 'detail', port: live.port }, 1)
                else demo.go({ name: 'savedEditor', id: profile.id }, 1)
              }}
              onKeyDown={(e) => {
                if (e.target === e.currentTarget && (e.key === 'Enter' || e.key === ' ')) {
                  e.preventDefault()
                  if (live) demo.go({ name: 'detail', port: live.port }, 1)
                  else demo.go({ name: 'savedEditor', id: profile.id }, 1)
                }
              }}
            >
              <span className={styles.portLabel}>
                {isStarting ? (
                  <FlickerSpinner grids={LOADING_GRIDS} variant="5x5" size={10} onColor="rgb(235 235 245 / 60%)" offColor="rgb(235 235 245 / 12%)" title={l.text('Starting…')} />
                ) : (
                  <Colon state={live ? live.status : isRunning ? 'on' : 'idle'} color={color} />
                )}
                <span className={styles.rowPort} style={{ color: isStarting ? 'rgb(235 235 245 / 60%)' : color }}>
                  {profile.port}
                </span>
              </span>
              <span className={styles.rowMain}>
                <span className={styles.rowName} title={profile.name}>
                  {profile.name}
                </span>
                <span className={styles.rowSub} style={{ color: '#EBEBF599' }}>
                  {flash === String(profile.id) ? (
                    <span className={styles.ellipsis}>{`Opened localhost:${profile.port}`}</span>
                  ) : isStarting ? (
                    <span className={styles.ellipsis}>{l.text('Starting…')}</span>
                  ) : (
                    <span className={styles.ellipsis} dir="ltr">
                      <span className={styles.mono}>{profile.command}</span>
                      <span className={styles.t3}>
                        {live ? ` · ${formatMemory(live.memory)}` : ` · ${shortFolderPath(profile.directory)}`}
                      </span>
                    </span>
                  )}
                </span>
              </span>

              {isRunning ? (
                <>
                  <span className={styles.savedStatusIdle}>
                    <span className={`${styles.caption} ${styles.t3}`}>{l.text('Running')}</span>
                  </span>
                  <span className={styles.rowActions}>
                    <button
                      type="button"
                      className={styles.rowAction}
                      aria-label={l.format('Edit %@', profile.name)}
                      title={l.text('Edit')}
                      onClick={(e) => {
                        e.stopPropagation()
                        demo.go({ name: 'savedEditor', id: profile.id }, 1)
                      }}
                    >
                      <svg width="11" height="11" viewBox="0 0 16 16" aria-hidden>
                        <path d="m3 10 7-7 3 3-7 7-4 1 1-4Z M9 4l3 3" fill="none" stroke="rgb(245 245 247 / 80%)" strokeWidth="1.4" strokeLinejoin="round" />
                      </svg>
                    </button>
                    <button
                      type="button"
                      className={styles.rowAction}
                      aria-label={l.text('Stop')}
                      title={l.text('Stop')}
                      onClick={(e) => {
                        e.stopPropagation()
                        demo.stopSaved(profile)
                      }}
                    >
                      <svg width="12" height="12" viewBox="0 0 12 12" aria-hidden>
                        <rect x="2.5" y="2.5" width="7" height="7" rx="1.5" fill="rgb(245 245 247 / 80%)" />
                      </svg>
                    </button>
                    <button
                      type="button"
                      className={styles.rowAction}
                      aria-label={l.text('Open in browser')}
                      title={l.text('Open in browser')}
                      onClick={(e) => {
                        e.stopPropagation()
                        trigger(String(profile.id))
                      }}
                    >
                      <OpenIcon />
                    </button>
                  </span>
                </>
              ) : isStarting ? (
                <span className={styles.rowActions}>
                  <button
                    type="button"
                    className={styles.rowAction}
                    aria-label={l.text('Stop')}
                    title={l.text('Stop')}
                    onClick={(e) => {
                      e.stopPropagation()
                      demo.stopSaved(profile)
                    }}
                  >
                    <svg width="12" height="12" viewBox="0 0 12 12" aria-hidden>
                      <rect x="2.5" y="2.5" width="7" height="7" rx="1.5" fill="rgb(245 245 247 / 80%)" />
                    </svg>
                  </button>
                </span>
              ) : (
                <span className={styles.savedTrailing}>
                  <button
                    type="button"
                    className={`${styles.rowAction} ${styles.savedEditHover}`}
                    aria-label={l.format('Edit %@', profile.name)}
                    title={l.text('Edit')}
                    onClick={(e) => {
                      e.stopPropagation()
                      demo.go({ name: 'savedEditor', id: profile.id }, 1)
                    }}
                  >
                    <svg width="11" height="11" viewBox="0 0 16 16" aria-hidden>
                      <path d="m3 10 7-7 3 3-7 7-4 1 1-4Z M9 4l3 3" fill="none" stroke="rgb(245 245 247 / 80%)" strokeWidth="1.4" strokeLinejoin="round" />
                    </svg>
                  </button>
                  <button
                    type="button"
                    className={styles.savedPlayBtn}
                    aria-label={l.format('Start %@', profile.name)}
                    title={l.text('Start')}
                    onClick={(e) => {
                      e.stopPropagation()
                      demo.startSaved(profile)
                    }}
                  >
                    <PlayIcon color="rgb(245 245 247 / 80%)" />
                  </button>
                </span>
              )}
            </div>
          )
        })}
      </div>
    </section>
  )
}

function SavedProfileEditor({ demo, l, existing, prefill }: { demo: Demo; l: Localizer; existing?: SavedProfile; prefill?: Server }) {
  const [name, setName] = useState(existing?.name ?? prefill?.name ?? '')
  const [directory, setDirectory] = useState(existing?.directory ?? prefill?.info.find(([k]) => k === 'Folder')?.[1] ?? '')
  const [port, setPort] = useState(existing?.port ?? prefill?.port ?? '')
  const [command, setCommand] = useState(existing?.command ?? prefill?.info.find(([k]) => k === 'Command')?.[1] ?? '')
  const [framework, setFramework] = useState<string | undefined>(existing?.framework ?? prefill?.info.find(([k]) => k === 'Framework')?.[1])
  const [lastSample, setLastSample] = useState<(typeof SAMPLE_PROJECTS)[number] | null>(null)
  const [choosingFolder, setChoosingFolder] = useState(false)
  const folderTrigger = useRef<HTMLButtonElement>(null)
  const folderChoice = useRef<HTMLButtonElement>(null)
  const back = () => demo.go({ name: 'list' }, -1)

  const unsavedRunning = demo.running.filter((s) => !s.container && !demo.saved.some((p) => matchesSavedProfile(p, s)))

  const applySampleProject = (sample: (typeof SAMPLE_PROJECTS)[number]) => {
    setDirectory(sample.directory)
    setFramework(sample.framework)
    if (!name.trim() || name === lastSample?.name) setName(sample.name)
    if (!command.trim() || command === lastSample?.command) setCommand(sample.command)
    if (!port.trim() || port === lastSample?.port) setPort(sample.port)
    setLastSample(sample)
    setChoosingFolder(false)
    requestAnimationFrame(() => folderTrigger.current?.focus())
  }

  const closeFolderPicker = () => {
    setChoosingFolder(false)
    requestAnimationFrame(() => folderTrigger.current?.focus())
  }

  useEffect(() => {
    if (choosingFolder) folderChoice.current?.focus()
  }, [choosingFolder])

  // Folder existence is simulated in the web demo: accept ~/... or /... paths.
  const folderValid = directory.trim().startsWith('/') || directory.trim().startsWith('~/')
  const valid =
    name.trim().length > 0 &&
    folderValid &&
    /^\d+$/.test(port.trim()) &&
    Number(port.trim()) >= 1 &&
    Number(port.trim()) <= 65535 &&
    command.trim().length > 0

  if (choosingFolder) {
    return (
      <div
        onKeyDown={(e) => {
          if (e.key === 'Escape') {
            e.preventDefault()
            closeFolderPicker()
          }
        }}
      >
        <div className={styles.popHead}>
          <Header title={l.text('Choose Folder')} onBack={closeFolderPicker} backLabel={l.text('Back')} />
        </div>
        <div className={`${styles.popSection} ${styles.savedPickerList}`}>
          {SAMPLE_PROJECTS.map((sample, idx) => (
            <button
              key={sample.directory}
              ref={idx === 0 ? folderChoice : undefined}
              type="button"
              className={styles.savedPickerItem}
              onClick={() => applySampleProject(sample)}
              dir="ltr"
            >
              <span className={styles.savedPickerPath}>{sample.directory}</span>
              <span className={styles.savedPickerMeta}>
                {sample.framework} · {sample.command}
              </span>
            </button>
          ))}
        </div>
        <div className={`${styles.popSection} ${styles.actions}`}>
          <button type="button" className={styles.secondaryAction} onClick={closeFolderPicker}>
            {l.text('Cancel')}
          </button>
        </div>
      </div>
    )
  }

  return (
    <form
      onSubmit={(e) => {
        e.preventDefault()
        if (!valid) return
        const payload = {
          name: name.trim(),
          directory: directory.trim(),
          port: String(Number(port.trim())),
          command: command.trim(),
          framework,
        }
        if (existing) demo.updateSaved(existing.id, payload)
        else demo.addSaved(payload)
        back()
      }}
      onKeyDown={(e) => {
        if (e.key === 'Escape') {
          e.preventDefault()
          back()
        }
      }}
    >
      <div className={styles.popHead} style={{ paddingBottom: 12 }}>
        <Header title={l.text(existing ? 'Edit saved server' : 'New saved server')} onBack={back} backLabel={l.text('Back')} />
      </div>
      <div className={`${styles.popSection} ${styles.savedForm}`}>
        {!existing && unsavedRunning.length > 0 && (
          <label className={styles.savedPrefill}>
            <span>{l.text('Fill from running server')}</span>
            <Chevron direction="down" />
            <select
              aria-label={l.text('Fill from running server')}
              value=""
              onChange={(e) => {
                const chosen = unsavedRunning.find((s) => s.port === e.target.value)
                if (!chosen) return
                setName(chosen.name)
                setDirectory(chosen.info.find(([k]) => k === 'Folder')?.[1] ?? `~/Code/${chosen.name}`)
                setPort(chosen.port)
                setCommand(chosen.info.find(([k]) => k === 'Command')?.[1] ?? 'npm run dev')
                setFramework(chosen.info.find(([k]) => k === 'Framework')?.[1])
              }}
            >
              <option value="" disabled>
                {l.text('Fill from running server')}
              </option>
              {unsavedRunning.map((s) => (
                <option key={s.port} value={s.port}>
                  :{s.port} {s.name}
                </option>
              ))}
            </select>
          </label>
        )}

        <label className={styles.savedField}>
          <span>{l.text('Name')}</span>
          <input
            aria-label={l.text('Name')}
            value={name}
            onChange={(e) => setName(e.target.value)}
            placeholder="Portfolio"
            autoComplete="off"
          />
        </label>

        <div className={styles.savedFieldGroup}>
          <div className={styles.savedFolder}>
            <label className={styles.savedField}>
              <span>{l.text('Folder')}</span>
              <input
                className={styles.monoInput}
                aria-label={l.text('Folder')}
                value={directory}
                onChange={(e) => {
                  const next = e.target.value
                  setDirectory(next)
                  const match = SAMPLE_PROJECTS.find((p) => p.directory === next.trim())
                  setFramework(match?.framework)
                  if (match) {
                    if (!name.trim() || name === lastSample?.name) setName(match.name)
                    if (!command.trim() || command === lastSample?.command) setCommand(match.command)
                    if (!port.trim() || port === lastSample?.port) setPort(match.port)
                    setLastSample(match)
                  }
                }}
                placeholder="~/Projects/portfolio"
                onBlur={() => {
                  const match = SAMPLE_PROJECTS.find((p) => p.directory === directory.trim())
                  if (!match) return
                  if (!name.trim()) setName(match.name)
                  if (!command.trim()) setCommand(match.command)
                  if (!port.trim()) setPort(match.port)
                }}
                autoComplete="off"
                dir="ltr"
              />
            </label>
            <button ref={folderTrigger} type="button" className={styles.secondaryAction} onClick={() => setChoosingFolder(true)}>
              {l.text('Choose Folder')}…
            </button>
          </div>
          {directory.trim().length > 0 && !folderValid ? (
            <span className={styles.savedWarn}>{l.text('Folder not found')}</span>
          ) : framework ? (
            <span className={styles.savedDetected}>{l.format('Detected %@', framework)}</span>
          ) : null}
        </div>

        <div className={styles.savedCommandRow}>
          <label className={styles.savedField}>
            <span>{l.text('Command')}</span>
            <input
              className={styles.monoInput}
              aria-label={l.text('Command')}
              value={command}
              onChange={(e) => setCommand(e.target.value)}
              placeholder="npm run dev"
              autoComplete="off"
              dir="ltr"
            />
          </label>
          <label className={`${styles.savedField} ${styles.savedPortField}`}>
            <span>{l.text('Port')}</span>
            <input
              className={styles.monoInput}
              aria-label={l.text('Port')}
              value={port}
              onChange={(e) => setPort(e.target.value)}
              placeholder="3000"
              autoComplete="off"
              dir="ltr"
            />
          </label>
        </div>

        <p className={styles.savedHint}>{l.text('Runs in your login shell. Keep tokens and secrets out of the command.')}</p>
      </div>
      <div className={`${styles.popSection} ${styles.actions}`}>
        {existing && (
          <button
            type="button"
            className={`${styles.control} ${styles.controlStop}`}
            style={{ width: 30, height: 30, borderRadius: 8 }}
            aria-label={l.format('Remove %@', existing.name)}
            title={l.text('Remove')}
            onClick={() => {
              demo.removeSaved(existing.id)
              back()
            }}
          >
            <svg width="12" height="12" viewBox="0 0 14 14" aria-hidden>
              <path d="M2.5 4h9M5 4V2.8c0-.4.3-.8.8-.8h2.4c.5 0 .8.4.8.8V4m-5.2 0 .5 7.2c0 .5.4.8.9.8h3.6c.5 0 .9-.3.9-.8L10.2 4" fill="none" stroke="#FF6961" strokeWidth="1.25" strokeLinecap="round" strokeLinejoin="round" />
            </svg>
          </button>
        )}
        <button type="button" className={styles.secondaryAction} onClick={back}>
          {l.text('Cancel')}
        </button>
        <button type="submit" className={styles.primaryAction} disabled={!valid}>
          {l.text('Save')}
        </button>
      </div>
    </form>
  )
}

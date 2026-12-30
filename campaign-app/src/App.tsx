import { useEffect, useState, type FormEvent, type MouseEvent as ReactMouseEvent } from 'react'
import './App.css'
import {
  ScrollText,
  Dices,
  Map as MapIcon,
  Pause,
  Play,
  Square,
  LogOut,
  Plus,
  Minus,
  Sparkles,
  Users,
  Wifi,
  WifiOff,
} from 'lucide-react'

import { supabase, supabaseConfigured, supabasePublishableKey } from './lib/supabase'
import { DmControl } from './DmControl'

type RoomResult = {
  room_id: string
  room_code: string
}

const ACTIVE_ROOM_STORAGE_KEY = 'grahang.activeRoom'

function readStoredRoom(): RoomResult | null {
  try {
    const raw = window.localStorage.getItem(ACTIVE_ROOM_STORAGE_KEY)
    if (!raw) return null
    const parsed = JSON.parse(raw) as Partial<RoomResult> | null
    if (!parsed || typeof parsed.room_id !== 'string' || !parsed.room_id) return null
    if (typeof parsed.room_code !== 'string') return null
    return { room_id: parsed.room_id, room_code: parsed.room_code }
  } catch {
    return null
  }
}

function saveStoredRoom(room: RoomResult) {
  try {
    window.localStorage.setItem(ACTIVE_ROOM_STORAGE_KEY, JSON.stringify(room))
  } catch {
    // Storage can be full or blocked; the room still works without it.
  }
}

function clearStoredRoom() {
  try {
    window.localStorage.removeItem(ACTIVE_ROOM_STORAGE_KEY)
  } catch {
    // Ignore storage errors.
  }
}

type RoomState = {
  tokens?: Record<string, { x: number; y: number }>
  [key: string]: unknown
}

type RoomRecord = {
  id: string
  campaign_id: string
  owner_id: string
  name: string
  room_code: string
  state: RoomState
  map_name: string
  status: string
  revision: number
}

type RoomMember = {
  user_id: string
  role: string
  display_name: string
}

type CharacterSheet = {
  name: string
  className: string
  level: number
  species: string
  hp: number
  maxHp: number
  tempHp: number
  ac: number
  initiative: number
  speed: number
  passivePerception: number
}

type CharacterRecord = {
  id: string
  owner_id: string
  name: string
  sheet: CharacterSheet
}

type CampaignEvent = {
  id: string
  event_type: string
  payload: Record<string, unknown>
  created_at: string
}

type CampaignSnapshot = {
  id: string
  revision: number
  kind: 'manual' | 'round' | 'encounter'
  created_at: string
}

type CampaignRun = {
  id: string
  status: 'active' | 'ended' | 'wiped'
  floor_number: number
  floor_template_id: string
  floor_seed: string
  temporary_inventory: unknown[]
  temporary_buffs: unknown[]
  meta_payout: number
}

type WipeProposal = {
  id: string
  reason: string
  status: 'pending' | 'confirmed' | 'cancelled'
}

type HubUpgrade = {
  id: string
  name: string
  description: string
  cost: number
}

type RunFloorState = {
  floor_template_id: string
  gimmick_id: string | null
  enemy_ids: string[]
  reward_ids: string[]
  shop_offer_ids: string[]
  encounter_status: 'ready' | 'active' | 'cleared'
  state: Record<string, unknown>
}

type AiDmRoomState = {
  paused: boolean
  turn_status: 'idle' | 'active' | 'cancelling' | 'cancelled'
  active_request_id: string | null
}

type RoomNpc = {
  id: string
  name: string
  npc_type: string
  ac: number
  hp: number
  max_hp: number
  discovered: boolean
  revealed: boolean
  x: number
  y: number
  disposition: 'friendly' | 'neutral' | 'hostile'
  notes: string
  dead?: boolean
  conditions?: string[]
  floor_enemy?: boolean
}

type CombatState = {
  room_id: string
  round: number
  active_entry_id: string | null
}

type CombatEntry = {
  id: string
  room_id: string
  token_kind: 'player' | 'npc' | 'dm'
  token_id: string | null
  display_name: string
  initiative_roll: number
  conditions: string[]
  dead: boolean
  hidden: boolean
  seq: number
}

const defaultAiDmState: AiDmRoomState = {
  paused: false,
  turn_status: 'idle',
  active_request_id: null,
}

function aiErrorMessage(code: unknown, fallback: unknown) {
  switch (code) {
    case 'ai_paused':
      return 'AI-DM sedang dijeda oleh host.'
    case 'ai_turn_active':
      return 'AI-DM sedang menjalankan giliran lain.'
    case 'ai_cancelled':
      return 'Giliran AI-DM dibatalkan.'
    case 'ai_timeout':
      return 'AI-DM tidak merespons tepat waktu. Coba lagi.'
    case 'ai_rate_limited':
      return 'Terlalu banyak permintaan AI-DM. Tunggu sebentar lalu coba lagi.'
    case 'action_too_long':
      return 'Aksi terlalu panjang. Maksimal 500 karakter.'
    case 'ai_turn_error':
      return 'AI-DM belum bisa dijalankan. Coba lagi.'
    default:
      return String(fallback || 'AI-DM gagal menjalankan giliran.')
  }
}

function App() {
  const [displayName, setDisplayName] = useState('')
  const [userId, setUserId] = useState<string | null>(null)
  const [authMessage, setAuthMessage] = useState('')
  const [campaignName, setCampaignName] = useState('Campaign AscendHQ')
  const [roomName, setRoomName] = useState('Gudang Pelabuhan')
  const [roomCode, setRoomCode] = useState('')
  const [roomResult, setRoomResult] = useState<RoomResult | null>(null)
  const [roomRecord, setRoomRecord] = useState<RoomRecord | null>(null)
  const [roomMembers, setRoomMembers] = useState<RoomMember[]>([])
  const [characters, setCharacters] = useState<CharacterRecord[]>([])
  const [sheetOpen, setSheetOpen] = useState(false)
  const [sheet, setSheet] = useState<CharacterSheet>({
    name: '',
    className: 'Fighter',
    level: 1,
    species: 'Human',
    hp: 10,
    maxHp: 10,
    tempHp: 0,
    ac: 10,
    initiative: 0,
    speed: 30,
    passivePerception: 10,
  })
  const [diceQueue, setDiceQueue] = useState<string[]>([])
  const [diceMode, setDiceMode] = useState<'normal' | 'advantage' | 'disadvantage'>('normal')
  const [diceModifier, setDiceModifier] = useState(0)
  const [diceAnimating, setDiceAnimating] = useState(false)
  const [diceResult, setDiceResult] = useState('')
  const [mobilePanel, setMobilePanel] = useState<'map' | 'party' | 'dice' | 'log'>('map')
  const [roundEvents, setRoundEvents] = useState<CampaignEvent[]>([])
  const [aiAction, setAiAction] = useState('')
  const [aiBusy, setAiBusy] = useState(false)
  const [aiMessage, setAiMessage] = useState('')
  const [aiDmState, setAiDmState] = useState<AiDmRoomState>(defaultAiDmState)
  const [npcs, setNpcs] = useState<RoomNpc[]>([])
  const [combatState, setCombatState] = useState<CombatState | null>(null)
  const [combatEntries, setCombatEntries] = useState<CombatEntry[]>([])
  const [snapshots, setSnapshots] = useState<CampaignSnapshot[]>([])
  const [activeRun, setActiveRun] = useState<CampaignRun | null>(null)
  const [metaCurrency, setMetaCurrency] = useState({ balance: 0, lifetime_earned: 0 })
  const [wipeProposals, setWipeProposals] = useState<WipeProposal[]>([])
  const [runFloorState, setRunFloorState] = useState<RunFloorState | null>(null)
  const [hubUpgrades, setHubUpgrades] = useState<HubUpgrade[]>([])
  const [purchasedHubUpgrades, setPurchasedHubUpgrades] = useState<string[]>([])
  const [busy, setBusy] = useState(false)
  const [connectionStatus, setConnectionStatus] = useState<'connected' | 'reconnecting' | 'offline'>('connected')
  const [realtimeMessage, setRealtimeMessage] = useState('')

  useEffect(() => {
    if (!supabase) return

    supabase.auth.getSession().then(({ data }) => {
      setUserId(data.session?.user.id ?? null)
    })

    const { data } = supabase.auth.onAuthStateChange((_event, session) => {
      setUserId(session?.user.id ?? null)
    })

    return () => data.subscription.unsubscribe()
  }, [])

  useEffect(() => {
    if (!supabase || !userId || roomResult) return
    const currentUserId = userId
    const stored = readStoredRoom()
    if (!stored) return
    const storedRoom = stored
    let cancelled = false

    async function restoreRoom() {
      if (!supabase) return
      const { data: activeMember, error } = await supabase
        .from('room_members')
        .select('room_id')
        .eq('room_id', storedRoom.room_id)
        .eq('user_id', currentUserId)
        .is('left_at', null)
        .maybeSingle()
      if (cancelled) return
      if (error) return
      if (!activeMember) {
        clearStoredRoom()
        return
      }
      setRoomResult(storedRoom)
    }

    void restoreRoom()
    return () => {
      cancelled = true
    }
  }, [userId, roomResult])

  async function enterGuest(event: FormEvent) {
    event.preventDefault()
    if (!supabase) return

    setBusy(true)
    setAuthMessage('')
    const { data, error } = await supabase.auth.signInAnonymously({
      options: {
        data: { display_name: displayName.trim() },
      },
    })
    if (!error) {
      setUserId(data.user?.id ?? null)
    } else {
      setAuthMessage(error.message)
    }
    setBusy(false)
  }

  async function signOut() {
    if (!supabase) return
    clearStoredRoom()
    await supabase.auth.signOut()
    setRoomResult(null)
    setRoomRecord(null)
    setRoomMembers([])
    setNpcs([])
    setCombatState(null)
    setCombatEntries([])
  }

  async function createRoom(event: FormEvent) {
    event.preventDefault()
    if (!supabase) return

    setBusy(true)
    setAuthMessage('')
    const { data, error } = await supabase.rpc('create_campaign_room', {
      p_campaign_name: campaignName,
      p_room_name: roomName,
    })
    if (error) {
      setAuthMessage(error.message)
      setBusy(false)
      return
    }

    const result = (Array.isArray(data) ? data[0] : data) as RoomResult
    setRoomResult(result)
    saveStoredRoom(result)
    setBusy(false)
  }

  async function joinRoom(event: FormEvent) {
    event.preventDefault()
    if (!supabase) return

    setBusy(true)
    setAuthMessage('')
    const { data, error } = await supabase.rpc('join_room_by_code', {
      p_room_code: roomCode.trim(),
    })
    if (error) {
      setAuthMessage(error.message)
      setBusy(false)
      return
    }

    const joinedRoom = { room_id: String(data), room_code: roomCode.trim().toUpperCase() }
    setRoomResult(joinedRoom)
    saveStoredRoom(joinedRoom)
    setBusy(false)
  }

  function returnToLobby(message: string) {
    clearStoredRoom()
    setRoomResult(null)
    setRoomRecord(null)
    setRoomMembers([])
    setCharacters([])
    setNpcs([])
    setCombatState(null)
    setCombatEntries([])
    setActiveRun(null)
    setRunFloorState(null)
    setWipeProposals([])
    setRoundEvents([])
    setSnapshots([])
    setAuthMessage(message)
  }

  async function removeRoomMember(member: RoomMember) {
    if (!supabase || !roomResult) return
    if (!window.confirm(`Keluarkan ${member.display_name} dari room? Pemain ini tidak bisa gabung lagi.`)) return
    setBusy(true)
    const { error } = await supabase.rpc('remove_room_member', {
      p_room_id: roomResult.room_id,
      p_user_id: member.user_id,
    })
    if (error) setAuthMessage(error.message)
    setBusy(false)
  }

  useEffect(() => {
    if (!supabase || !roomResult) {
      return
    }

    const roomId = roomResult.room_id
    let channel: ReturnType<typeof supabase.channel> | null = null

    async function loadRoom() {
      if (!supabase) return
      const { data, error } = await supabase
        .from('rooms')
        .select('id,campaign_id,owner_id,name,room_code,state,map_name,status,revision')
        .eq('id', roomId)
        .single()

      if (error) {
        if (error.code === 'PGRST116') returnToLobby('Kamu dikeluarkan dari room oleh host.')
        return
      }
      if (data) {
        setRoomRecord(data as unknown as RoomRecord)
        setRoomName(data.name)
      }
    }

    async function loadMembers() {
      if (!supabase) return
      const { data: members, error: membersError } = await supabase
        .from('room_members')
        .select('user_id,role')
        .eq('room_id', roomId)
        .is('left_at', null)

      if (membersError || !members) {
        setRoomMembers([])
        return
      }

      if (userId && !members.some((member) => member.user_id === userId)) {
        returnToLobby('Kamu dikeluarkan dari room oleh host.')
        return
      }

      const userIds = members.map((member) => member.user_id)
      if (userIds.length === 0) {
        setRoomMembers([])
        return
      }

      const { data: profiles } = await supabase
        .from('profiles')
        .select('id,display_name')
        .in('id', userIds)

      const names = new Map(
        (profiles ?? []).map((profile) => [profile.id, profile.display_name]),
      )

      setRoomMembers(
        members.map((member) => ({
          user_id: member.user_id,
          role: member.role,
          display_name: names.get(member.user_id) || 'Player',
        })),
      )
    }

    async function loadCharacters() {
      if (!supabase) return
      const { data, error } = await supabase
        .from('characters')
        .select('id,owner_id,name,sheet')
        .eq('room_id', roomId)

      if (!error) setCharacters((data ?? []) as CharacterRecord[])
    }

    async function loadEvents() {
      if (!supabase) return
      const { data, error } = await supabase
        .from('campaign_events')
        .select('id,event_type,payload,created_at')
        .eq('room_id', roomId)
        .order('created_at', { ascending: false })
        .limit(30)

      if (!error) setRoundEvents((data ?? []) as CampaignEvent[])
    }

    async function loadSnapshots() {
      if (!supabase) return
      const { data, error } = await supabase
        .from('campaign_snapshots')
        .select('id,revision,kind,created_at')
        .eq('room_id', roomId)
        .order('created_at', { ascending: false })
        .limit(20)

      if (!error) setSnapshots((data ?? []) as CampaignSnapshot[])
    }

    async function loadAiDmState() {
      if (!supabase) return
      const { data, error } = await supabase
        .from('ai_dm_room_state')
        .select('paused,turn_status,active_request_id')
        .eq('room_id', roomId)
        .maybeSingle()
      if (!error) setAiDmState((data ?? defaultAiDmState) as AiDmRoomState)
    }

    async function loadNpcs() {
      if (!supabase) return
      const { data, error } = await supabase
        .from('room_npcs')
        .select('id,name,npc_type,discovered,revealed,x,y,disposition,floor_enemy')
        .eq('room_id', roomId)
        .order('created_at', { ascending: true })

      if (error) return
      const base = (data ?? []) as RoomNpc[]
      // Load secrets (host only; non-host gets empty via RLS)
      const ids = base.map((n) => n.id)
      let secrets: Record<string, { ac: number; hp: number; max_hp: number; notes: string; dead?: boolean; conditions?: string[] }> = {}
      if (ids.length) {
        const { data: secretData } = await supabase
          .from('room_npc_secrets')
          .select('npc_id,ac,hp,max_hp,notes,dead,conditions')
          .in('npc_id', ids)
        for (const s of secretData ?? []) {
          secrets[s.npc_id] = { ac: s.ac, hp: s.hp, max_hp: s.max_hp, notes: s.notes, dead: s.dead, conditions: s.conditions }
        }
      }
      const merged = base.map((n) => ({
        ...n,
        ac: secrets[n.id]?.ac ?? 0,
        hp: secrets[n.id]?.hp ?? 0,
        max_hp: secrets[n.id]?.max_hp ?? 0,
        notes: secrets[n.id]?.notes ?? '',
        dead: secrets[n.id]?.dead ?? false,
        conditions: secrets[n.id]?.conditions ?? [],
      }))
      setNpcs(merged)
    }

    async function loadCombat() {
      if (!supabase) return
      const [{ data: state }, { data: entries }] = await Promise.all([
        supabase
          .from('room_combat_state')
          .select('room_id,round,active_entry_id')
          .eq('room_id', roomId)
          .maybeSingle(),
        supabase
          .from('room_combat_initiative')
          .select('id,room_id,token_kind,token_id,display_name,initiative_roll,conditions,dead,hidden,seq')
          .eq('room_id', roomId)
          .order('initiative_roll', { ascending: false })
          .order('seq', { ascending: true })
          .order('created_at', { ascending: true }),
      ])
      setCombatState((state ?? null) as CombatState | null)
      setCombatEntries((entries ?? []) as CombatEntry[])
    }

    async function loadRoguelite() {
      if (!supabase) return

      const [{ data: campaign }, { data: run }] = await Promise.all([
          supabase
            .from('rooms')
            .select('campaign_id')
            .eq('id', roomId)
            .single(),
          supabase
            .from('campaign_runs')
            .select('id,status,floor_number,floor_template_id,floor_seed,temporary_inventory,temporary_buffs,meta_payout')
            .eq('room_id', roomId)
            .eq('status', 'active')
            .order('started_at', { ascending: false })
            .limit(1)
            .maybeSingle(),
        ])

      setActiveRun((run ?? null) as CampaignRun | null)

      if (run) {
        const { data: floorState } = await supabase
          .from('run_floor_state')
          .select('floor_template_id,gimmick_id,enemy_ids,reward_ids,shop_offer_ids,encounter_status,state')
          .eq('run_id', run.id)
          .maybeSingle()
        setRunFloorState((floorState ?? null) as RunFloorState | null)
      } else {
        setRunFloorState(null)
      }

      if (campaign) {
        const [
          { data: campaignCurrency },
          { data: campaignProposals },
          { data: hubCatalog },
          { data: ownedHubUpgrades },
        ] = await Promise.all([
          supabase
            .from('party_meta_currency')
            .select('balance,lifetime_earned')
            .eq('campaign_id', campaign.campaign_id)
            .maybeSingle(),
          supabase
            .from('wipe_proposals')
            .select('id,reason,status')
            .eq('campaign_id', campaign.campaign_id)
            .eq('status', 'pending')
            .order('created_at', { ascending: false }),
          supabase
            .from('hub_upgrade_definitions')
            .select('id,name,description,cost')
            .eq('enabled', true),
          supabase
            .from('party_hub_upgrades')
            .select('upgrade_id')
            .eq('campaign_id', campaign.campaign_id),
        ])
        setMetaCurrency((campaignCurrency ?? { balance: 0, lifetime_earned: 0 }) as { balance: number; lifetime_earned: number })
        setWipeProposals((campaignProposals ?? []) as WipeProposal[])
        setHubUpgrades((hubCatalog ?? []) as HubUpgrade[])
        setPurchasedHubUpgrades((ownedHubUpgrades ?? []).map((item) => item.upgrade_id))
      }
    }

    void loadRoom()
    void loadMembers()
    void loadCharacters()
    void loadEvents()
    void loadSnapshots()
    void loadRoguelite()
    void loadAiDmState()
    void loadNpcs()
    void loadCombat()

    channel = supabase
      .channel(`room-${roomId}`)
      .on(
        'postgres_changes',
        { event: '*', schema: 'public', table: 'rooms', filter: `id=eq.${roomId}` },
        () => void loadRoom(),
      )
      .on(
        'postgres_changes',
        { event: '*', schema: 'public', table: 'room_members', filter: `room_id=eq.${roomId}` },
        () => void loadMembers(),
      )
      .on(
        'postgres_changes',
        { event: '*', schema: 'public', table: 'characters', filter: `room_id=eq.${roomId}` },
        () => void loadCharacters(),
      )
      .on(
        'postgres_changes',
        { event: '*', schema: 'public', table: 'campaign_events', filter: `room_id=eq.${roomId}` },
        () => void loadEvents(),
      )
      .on(
        'postgres_changes',
        { event: '*', schema: 'public', table: 'campaign_snapshots', filter: `room_id=eq.${roomId}` },
        () => void loadSnapshots(),
      )
      .on(
        'postgres_changes',
        { event: '*', schema: 'public', table: 'campaign_runs' },
        () => void loadRoguelite(),
      )
      .on(
        'postgres_changes',
        { event: '*', schema: 'public', table: 'party_meta_currency' },
        () => void loadRoguelite(),
      )
      .on(
        'postgres_changes',
        { event: '*', schema: 'public', table: 'wipe_proposals' },
        () => void loadRoguelite(),
      )
      .on(
        'postgres_changes',
        { event: '*', schema: 'public', table: 'run_floor_state' },
        () => void loadRoguelite(),
      )
      .on(
        'postgres_changes',
        { event: '*', schema: 'public', table: 'party_hub_upgrades' },
        () => void loadRoguelite(),
      )
      .on(
        'postgres_changes',
        { event: '*', schema: 'public', table: 'ai_dm_room_state', filter: `room_id=eq.${roomId}` },
        () => void loadAiDmState(),
      )
      .on(
        'postgres_changes',
        { event: '*', schema: 'public', table: 'room_npcs', filter: `room_id=eq.${roomId}` },
        () => void loadNpcs(),
      )
      .on(
        'postgres_changes',
        { event: '*', schema: 'public', table: 'room_combat_state', filter: `room_id=eq.${roomId}` },
        () => void loadCombat(),
      )
      .on(
        'postgres_changes',
        { event: '*', schema: 'public', table: 'room_combat_initiative', filter: `room_id=eq.${roomId}` },
        () => void loadCombat(),
      )
      .subscribe((status) => {
        if (status === 'SUBSCRIBED') {
          setConnectionStatus('connected')
          setRealtimeMessage('')
          void loadRoom()
          void loadMembers()
          void loadCharacters()
          void loadEvents()
          void loadSnapshots()
          void loadRoguelite()
          void loadAiDmState()
          void loadNpcs()
          void loadCombat()
        } else if (status === 'CHANNEL_ERROR' || status === 'TIMED_OUT') {
          setConnectionStatus('reconnecting')
          setRealtimeMessage(
            status === 'TIMED_OUT'
              ? 'Koneksi realtime ke server habis waktu. Mencoba menyambung ulang...'
              : 'Koneksi realtime bermasalah. Mencoba menyambung ulang...',
          )
        } else if (status === 'CLOSED') {
          setConnectionStatus('reconnecting')
        }
      })

    const rehydrate = () => {
      if (!navigator.onLine) {
        setConnectionStatus('offline')
        return
      }
      setConnectionStatus('reconnecting')
      void loadRoom()
      void loadMembers()
      void loadCharacters()
      void loadEvents()
      void loadSnapshots()
      void loadRoguelite()
      void loadAiDmState()
      // NPC/secrets rely on realtime; avoid repeated polling on room_npc_secrets.
    }
    const handleOffline = () => setConnectionStatus('offline')
    const handleOnline = () => rehydrate()
    const handleVisibility = () => {
      if (!document.hidden) rehydrate()
    }
    window.addEventListener('online', handleOnline)
    window.addEventListener('offline', handleOffline)
    window.addEventListener('focus', rehydrate)
    document.addEventListener('visibilitychange', handleVisibility)

    // Kicked players may miss the realtime event (RLS closes access), so poll membership.
    const membershipPoll = window.setInterval(() => {
      void loadMembers()
    }, 30000)

    return () => {
      window.clearInterval(membershipPoll)
      window.removeEventListener('online', handleOnline)
      window.removeEventListener('offline', handleOffline)
      window.removeEventListener('focus', rehydrate)
      document.removeEventListener('visibilitychange', handleVisibility)
      if (channel) void supabase?.removeChannel(channel)
    }
  }, [roomResult, userId])

  async function moveToken(event: ReactMouseEvent<HTMLDivElement>) {
    if (!supabase || !roomResult || !userId) return
    const rect = event.currentTarget.getBoundingClientRect()
    const x = Math.max(0, Math.min(11, Math.floor(((event.clientX - rect.left) / rect.width) * 12)))
    const y = Math.max(0, Math.min(7, Math.floor(((event.clientY - rect.top) / rect.height) * 8)))

    const { error } = await supabase.rpc('update_room_token', {
      p_room_id: roomResult.room_id,
      p_x: x,
      p_y: y,
    })
    if (error) {
      setAuthMessage(error.message)
      setDiceAnimating(false)
    }
  }

  async function reloadCombat() {
    if (!supabase || !roomResult) return
    const roomId = roomResult.room_id
    const [{ data: state }, { data: entries }] = await Promise.all([
      supabase
        .from('room_combat_state')
        .select('room_id,round,active_entry_id')
        .eq('room_id', roomId)
        .maybeSingle(),
      supabase
        .from('room_combat_initiative')
        .select('id,room_id,token_kind,token_id,display_name,initiative_roll,conditions,dead,hidden,seq')
        .eq('room_id', roomId)
        .order('initiative_roll', { ascending: false })
        .order('seq', { ascending: true })
        .order('created_at', { ascending: true }),
    ])
    setCombatState((state ?? null) as CombatState | null)
    setCombatEntries((entries ?? []) as CombatEntry[])
  }

  async function reloadNpcs() {
    if (!supabase || !roomResult) return
    const roomId = roomResult.room_id
    const { data, error } = await supabase
      .from('room_npcs')
      .select('id,name,npc_type,discovered,revealed,x,y,disposition,floor_enemy')
      .eq('room_id', roomId)
      .order('created_at', { ascending: true })
    if (error) return
    const base = (data ?? []) as RoomNpc[]
    const ids = base.map((n) => n.id)
    let secrets: Record<string, { ac: number; hp: number; max_hp: number; notes: string; dead?: boolean; conditions?: string[] }> = {}
    if (ids.length) {
      const { data: secretData } = await supabase
        .from('room_npc_secrets')
        .select('npc_id,ac,hp,max_hp,notes,dead,conditions')
        .in('npc_id', ids)
      for (const s of secretData ?? []) {
        secrets[s.npc_id] = { ac: s.ac, hp: s.hp, max_hp: s.max_hp, notes: s.notes, dead: s.dead, conditions: s.conditions }
      }
    }
    const merged = base.map((n) => ({
      ...n,
      ac: secrets[n.id]?.ac ?? 0,
      hp: secrets[n.id]?.hp ?? 0,
      max_hp: secrets[n.id]?.max_hp ?? 0,
      notes: secrets[n.id]?.notes ?? '',
      dead: secrets[n.id]?.dead ?? false,
      conditions: secrets[n.id]?.conditions ?? [],
    }))
    setNpcs(merged)
  }

  async function startCombat() {
    if (!supabase || !roomResult || !isHost) return
    setBusy(true)
    const { error } = await supabase.rpc('ensure_combat_state', { p_room_id: roomResult.room_id })
    if (error) setAuthMessage(error.message)
    // add entries for characters
    for (const character of characters) {
      await supabase.rpc('add_initiative_entry', {
        p_room_id: roomResult.room_id,
        p_token_kind: 'player',
        p_token_id: character.id,
        p_display_name: character.name,
        p_initiative_roll: character.sheet?.initiative ?? 0,
        p_hidden: false,
      })
    }
    await reloadCombat()
    setBusy(false)
  }

  async function addCombatEntry(kind: 'player' | 'npc' | 'dm', name: string, roll: number, hidden: boolean) {
    if (!supabase || !roomResult || !isHost) return
    setBusy(true)
    const { error } = await supabase.rpc('add_initiative_entry', {
      p_room_id: roomResult.room_id,
      p_token_kind: kind,
      p_token_id: null,
      p_display_name: name,
      p_initiative_roll: roll,
      p_hidden: hidden,
    })
    if (error) setAuthMessage(error.message)
    await reloadCombat()
    setBusy(false)
  }

  async function updateCombatEntry(entryId: string, roll: number, conditions: string, dead: boolean, hidden: boolean | null = null) {
    if (!supabase || !roomResult || !isHost) return
    setBusy(true)
    const { error } = await supabase.rpc('update_initiative_entry', {
      p_room_id: roomResult.room_id,
      p_entry_id: entryId,
      p_initiative_roll: roll,
      p_conditions: conditions.split(',').map((c) => c.trim()).filter(Boolean),
      p_dead: dead,
      p_hidden: hidden,
    })
    if (error) setAuthMessage(error.message)
    await reloadCombat()
    setBusy(false)
  }

  async function removeCombatEntry(entryId: string) {
    if (!supabase || !roomResult || !isHost) return
    setBusy(true)
    const { error } = await supabase.rpc('remove_initiative_entry', {
      p_room_id: roomResult.room_id,
      p_entry_id: entryId,
    })
    if (error) setAuthMessage(error.message)
    await reloadCombat()
    setBusy(false)
  }

  async function nextTurn() {
    if (!supabase || !roomResult || !isHost) return
    setBusy(true)
    const { error } = await supabase.rpc('next_turn', { p_room_id: roomResult.room_id })
    if (error) setAuthMessage(error.message)
    await reloadCombat()
    setBusy(false)
  }

  function openSheet(member: RoomMember) {
    if (member.user_id !== userId) return
    const character = characters.find((item) => item.owner_id === member.user_id)
    setSheet(character?.sheet ?? {
      name: member.display_name,
      className: 'Fighter',
      level: 1,
      species: 'Human',
      hp: 10,
      maxHp: 10,
      tempHp: 0,
      ac: 10,
      initiative: 0,
      speed: 30,
      passivePerception: 10,
    })
    setSheetOpen(true)
  }

  async function saveSheet(event: FormEvent) {
    event.preventDefault()
    if (!supabase || !roomResult) return

    setBusy(true)
    const { error } = await supabase.rpc('upsert_room_character', {
      p_room_id: roomResult.room_id,
      p_name: sheet.name,
      p_class_name: sheet.className,
      p_level: sheet.level,
      p_species: sheet.species,
      p_hp: sheet.hp,
      p_max_hp: sheet.maxHp,
      p_temp_hp: sheet.tempHp,
      p_ac: sheet.ac,
      p_initiative: sheet.initiative,
      p_speed: sheet.speed,
      p_passive_perception: sheet.passivePerception,
    })
    if (error) setAuthMessage(error.message)
    else setSheetOpen(false)
    setBusy(false)
  }

  function updateSheetField<K extends keyof CharacterSheet>(field: K, value: CharacterSheet[K]) {
    setSheet((current) => ({ ...current, [field]: value }))
  }

  function addDie(die: string) {
    if (diceQueue.length >= 12) return
    const next = [...diceQueue, die]
    setDiceQueue(next)
    if (next.length !== 1 || next[0] !== 'd20') setDiceMode('normal')
  }

  async function rollDice() {
    if (!supabase || !roomResult || diceQueue.length === 0) return
    setBusy(true)
    setDiceAnimating(true)
    setDiceResult(diceQueue.join(' · '))
    const exactlyOneD20 = diceQueue.length === 1 && diceQueue[0] === 'd20'
    await new Promise((resolve) => window.setTimeout(resolve, 950))
    try {
      const { data, error } = await supabase.rpc('roll_room_dice', {
        p_room_id: roomResult.room_id,
        p_dice: diceQueue,
        p_modifier: diceModifier,
        p_mode: exactlyOneD20 ? diceMode : 'normal',
      })
      if (error) {
        setAuthMessage(error.message)
        setDiceAnimating(false)
      } else {
        setDiceResult(String(data))
        setDiceQueue([])
        setDiceModifier(0)
        setDiceMode('normal')
        setAuthMessage(`Total lemparan: ${String(data)}`)
        window.setTimeout(() => setDiceAnimating(false), 850)
      }
    } catch {
      setAuthMessage('Lemparan dadu gagal. Coba lagi.')
      setDiceAnimating(false)
    } finally {
      setBusy(false)
    }
  }

  async function changeHp(characterOwnerId: string, amount: number) {
    if (!supabase || !roomResult || characterOwnerId !== userId) return
    setBusy(true)
    const { error } = await supabase.rpc('change_room_character_hp', {
      p_room_id: roomResult.room_id,
      p_hp_change: amount,
      p_temporary_change: 0,
    })
    if (error) setAuthMessage(error.message)
    setBusy(false)
  }

  async function runAiDmTurn(event: FormEvent) {
    event.preventDefault()
    if (!supabase || !roomResult) return
    const action = aiAction.trim()
    if (!action) return
    if (action.length > 500) {
      setAiMessage('Aksi terlalu panjang. Maksimal 500 karakter.')
      return
    }

    setAiBusy(true)
    setAiMessage('')
    const { data: sessionData } = await supabase.auth.getSession()
    const accessToken = sessionData.session?.access_token
    if (!accessToken) {
      setAiMessage('Sesi login sudah berakhir.')
      setAiBusy(false)
      return
    }

    const requestId = typeof crypto.randomUUID === 'function'
      ? crypto.randomUUID()
      : `${Date.now()}-${Math.random().toString(16).slice(2)}`
    const supabaseUrl = import.meta.env.VITE_SUPABASE_URL
    try {
      const response = await fetch(`${supabaseUrl}/functions/v1/ai-dm-turn`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          apikey: supabasePublishableKey,
          Authorization: `Bearer ${accessToken}`,
        },
        body: JSON.stringify({ room_id: roomResult.room_id, action, request_id: requestId }),
      })
      const data = await response.json().catch(() => ({ error: 'Respons AI-DM tidak valid.' }))
      if (!response.ok) setAiMessage(aiErrorMessage(data.code, data.error))
      else {
        setAiMessage(String(data.narration || 'AI-DM selesai menjalankan giliran.'))
        setAiAction('')
      }
    } catch {
      setAiMessage('AI-DM tidak dapat dihubungi. Coba lagi.')
    } finally {
      setAiBusy(false)
    }
  }

  async function toggleAiPause() {
    if (!supabase || !roomResult || roomRecord?.owner_id !== userId) return
    setBusy(true)
    const { error } = await supabase.rpc('set_ai_dm_paused', {
      p_room_id: roomResult.room_id,
      p_paused: !aiDmState.paused,
    })
    if (error) setAuthMessage(error.message)
    setBusy(false)
  }

  async function cancelAiTurn() {
    if (!supabase || !roomResult || roomRecord?.owner_id !== userId) return
    setBusy(true)
    const { error } = await supabase.rpc('cancel_ai_dm_turn', {
      p_room_id: roomResult.room_id,
    })
    if (error) setAuthMessage(error.message)
    setBusy(false)
  }

  async function toggleNpcReveal(npc: RoomNpc) {
    if (!supabase || roomRecord?.owner_id !== userId) return
    const visible = npc.revealed || npc.discovered
    setBusy(true)
    const { error } = await supabase.rpc('set_npc_reveal', {
      p_npc_id: npc.id,
      p_revealed: !visible,
    })
    if (error) setAuthMessage(error.message)
    setBusy(false)
  }

  async function createCheckpoint(kind: 'manual' | 'round' | 'encounter') {
    if (!supabase || !roomResult) return
    setBusy(true)
    const { error } = await supabase.rpc('create_room_checkpoint', {
      p_room_id: roomResult.room_id,
      p_kind: kind,
    })
    if (error) setAuthMessage(error.message)
    setBusy(false)
  }

  async function restoreCheckpoint(snapshotId: string) {
    if (!supabase) return
    if (!window.confirm('Restore checkpoint ini? Perubahan setelah snapshot akan diganti.')) return
    setBusy(true)
    const { error } = await supabase.rpc('restore_room_checkpoint', {
      p_snapshot_id: snapshotId,
    })
    if (error) setAuthMessage(error.message)
    setBusy(false)
  }

  async function startRogueliteRun() {
    if (!supabase || !roomResult) return
    setBusy(true)
    const { error } = await supabase.rpc('start_roguelite_run', {
      p_room_id: roomResult.room_id,
    })
    if (error) setAuthMessage(error.message)
    setBusy(false)
  }

  async function clearRogueliteFloor() {
    if (!supabase || !activeRun) return
    setBusy(true)
    const { error } = await supabase.rpc('clear_roguelite_floor', {
      p_run_id: activeRun.id,
      p_expected_floor: activeRun.floor_number,
    })
    if (error) setAuthMessage(error.message)
    setBusy(false)
  }

  async function proposeWipe() {
    if (!supabase || !activeRun) return
    setBusy(true)
    const reason = 'AI-DM mendeteksi party wipe. Rewind diegetik menuju Floor 1.'
    const { error } = await supabase.rpc('propose_roguelite_wipe', {
      p_run_id: activeRun.id,
      p_reason: reason,
    })
    if (error) setAuthMessage(error.message)
    setBusy(false)
  }

  async function confirmWipe(proposalId: string) {
    if (!supabase) return
    if (!window.confirm('Konfirmasi wipe? Run dan temporary inventory akan reset ke Floor 1.')) return
    setBusy(true)
    const { error } = await supabase.rpc('confirm_roguelite_wipe', {
      p_proposal_id: proposalId,
    })
    if (error) setAuthMessage(error.message)
    setBusy(false)
  }

  async function collectLoot(lootId: string, source: 'reward' | 'shop') {
    if (!supabase || !activeRun) return
    setBusy(true)
    const { error } = await supabase.rpc('collect_run_loot', {
      p_run_id: activeRun.id,
      p_loot_id: lootId,
      p_source: source,
    })
    if (error) setAuthMessage(error.message)
    setBusy(false)
  }

  async function purchaseHubUpgrade(upgradeId: string) {
    if (!supabase || !roomRecord) return
    setBusy(true)
    const { error } = await supabase.rpc('purchase_hub_upgrade', {
      p_campaign_id: roomRecord.campaign_id,
      p_upgrade_id: upgradeId,
    })
    if (error) setAuthMessage(error.message)
    setBusy(false)
  }

  const isHost = roomRecord?.owner_id === userId
  const aiTurnActive = aiDmState.turn_status === 'active' || aiDmState.turn_status === 'cancelling'
  const aiBlocked = aiDmState.paused || aiTurnActive
  const aiStatusText = aiDmState.paused
    ? 'AI-DM dijeda oleh host.'
    : aiDmState.turn_status === 'cancelling'
      ? 'Menunggu giliran AI-DM berhenti...'
      : aiDmState.turn_status === 'active'
        ? 'AI-DM sedang menjalankan giliran...'
        : aiDmState.turn_status === 'cancelled'
          ? 'Giliran AI-DM terakhir dibatalkan.'
          : 'AI-DM siap.'

  return (
    <main className="app-shell">
      <header className="topbar">
        <div className="brand">
          <span className="brand-mark" aria-hidden="true">A</span>
          <div>
            <strong>AscendHQ</strong>
            <span>Campaign Room</span>
          </div>
        </div>
        {userId ? (
          <button className="icon-label-button" type="button" onClick={signOut}>
            <LogOut size={17} aria-hidden="true" />
            <span>Keluar</span>
          </button>
        ) : null}
      </header>

      {!supabaseConfigured || !supabase ? (
        <section className="room-panel">
          <h1>Konfigurasi belum lengkap</h1>
          <p>Isi `VITE_SUPABASE_URL` dan `VITE_SUPABASE_PUBLISHABLE_KEY` pada `.env`.</p>
        </section>
      ) : !userId ? (
        <section className="auth-layout">
          <div className="auth-intro">
            <span className="eyebrow">AI-Dungeon Master</span>
            <h1>Masuk ke campaign multiplayer</h1>
            <p>Tidak perlu email. Masukkan nama dan gunakan room code.</p>
          </div>

          <div className="auth-card">
            <h2>Masuk sebagai player</h2>
            <form onSubmit={enterGuest}>
              <label>
                Nama tampilan
                <input
                  value={displayName}
                  onChange={(event) => setDisplayName(event.target.value)}
                  placeholder="Nama player"
                  autoComplete="name"
                  required
                />
              </label>
              <button className="primary-button" type="submit" disabled={busy}>Masuk ke AscendHQ</button>
            </form>
            {authMessage ? <p className="form-message" role="status">{authMessage}</p> : null}
          </div>
        </section>
      ) : (
        <section className={`campaign-grid mobile-panel-${mobilePanel}${roomResult ? '' : ' no-room'}`} aria-label="Ruangan campaign">
          <article className="map-panel">
            {roomResult ? (
              <>
            <div className="panel-heading">
              <div>
                <span className="eyebrow">Campaign aktif</span>
                <h1><MapIcon size={20} aria-hidden="true" /> {roomName}</h1>
              </div>
              <span className="status">
                {connectionStatus === 'connected'
                  ? <Wifi size={14} aria-hidden="true" />
                  : <WifiOff size={14} aria-hidden="true" />}
                <i className={connectionStatus} />
                {connectionStatus === 'offline'
                  ? 'Offline'
                  : connectionStatus === 'reconnecting'
                    ? 'Reconnect'
                    : `${roomMembers.length} player${roomMembers.length === 1 ? '' : 's'} joined`}
              </span>
            </div>
            {realtimeMessage ? <p className="form-message" role="alert">{realtimeMessage}</p> : null}

            <div
              className="board"
              aria-label="Peta taktikal 12 kali 8"
              onClick={roomResult ? moveToken : undefined}
            >
              <span className="board-label">12 × 8 · 1 kotak = 5 ft</span>
              {roomMembers.map((member, index) => {
                const token = roomRecord?.state?.tokens?.[member.user_id]
                const x = token?.x ?? index % 12
                const y = token?.y ?? Math.floor(index / 12)
                const initials = member.display_name
                  .split(' ')
                  .map((part) => part[0])
                  .join('')
                  .slice(0, 2)
                  .toUpperCase()

                return (
                  <button
                    className={`token pc${member.user_id === userId ? ' active' : ''}`}
                    type="button"
                    key={member.user_id}
                    aria-label={member.display_name}
                    style={{
                      left: `${((x + 0.5) / 12) * 100}%`,
                      top: `${((y + 0.5) / 8) * 100}%`,
                    }}
                    onClick={(event) => event.stopPropagation()}
                  >
                    {initials}
                  </button>
                )
              })}
              {npcs.map((npc) => {
                const visible = npc.revealed || npc.discovered
                if (!isHost && !visible) return null
                return (
                  <button
                    className={`token npc${visible ? '' : ' hidden'}`}
                    type="button"
                    key={npc.id}
                    aria-label={visible || isHost ? npc.name : 'Token tersembunyi'}
                    title={visible || isHost ? (visible ? `${npc.name} · AC ${npc.ac} · HP ${npc.hp}/${npc.max_hp}` : `${npc.name} · tersembunyi`) : 'Tersembunyi'}
                    style={{
                      left: `${((npc.x + 0.5) / 12) * 100}%`,
                      top: `${((npc.y + 0.5) / 8) * 100}%`,
                    }}
                    onClick={(event) => event.stopPropagation()}
                  >
                    {visible || isHost ? (npc.name.trim().slice(0, 1).toUpperCase() || 'N') : '?'}
                  </button>
                )
              })}
            </div>

            <div className="player-strip" aria-label="Player aktif">
              {roomMembers.map((member) => {
                const character = characters.find((item) => item.owner_id === member.user_id)
                const stats = character?.sheet
                const initials = member.display_name
                  .split(' ')
                  .map((part) => part[0])
                  .join('')
                  .slice(0, 2)
                  .toUpperCase()

                return (
                  <div
                    className={`player-card${member.user_id === userId ? ' active' : ''}`}
                    key={member.user_id}
                    role="button"
                    tabIndex={0}
                    onClick={() => openSheet(member)}
                    onKeyDown={(event) => {
                      if (event.key === 'Enter' || event.key === ' ') openSheet(member)
                    }}
                  >
                    <span className="avatar">{initials}</span>
                    <span>
                      <strong>{stats?.name || member.display_name}</strong>
                      <small>
                        {stats
                          ? `${stats.className} ${stats.level} · HP ${stats.hp}/${stats.maxHp} · AC ${stats.ac}`
                          : `${member.role === 'host' ? 'Host · ' : ''}Buat character`}
                      </small>
                    </span>
                    {member.user_id === userId && stats ? (
                      <span className="card-hp-controls">
                        <button type="button" disabled={busy} aria-label="Kurangi HP" onClick={(event) => { event.stopPropagation(); void changeHp(member.user_id, -1) }}><Minus size={15} aria-hidden="true" /></button>
                        <button type="button" disabled={busy} aria-label="Tambah HP" onClick={(event) => { event.stopPropagation(); void changeHp(member.user_id, 1) }}><Plus size={15} aria-hidden="true" /></button>
                      </span>
                    ) : null}
                  </div>
                )
              })}
            </div>
              </>
            ) : (
              <section className="lobby-hero" aria-labelledby="lobby-title">
                <div className="lobby-hero-copy">
                  <h1 id="lobby-title">Petualangan dimulai di sini.</h1>
                  <p>
                    Rakit party dan jelajahi dungeon bersama AI-DM. Buat campaign baru atau gabung
                    menggunakan room code.
                  </p>
                </div>
                <div className="lobby-hero-art" aria-hidden="true">
                  <div className="lobby-hero-seal">
                    <Dices size={72} strokeWidth={1.2} />
                  </div>
                </div>
                <div className="lobby-hero-actions">
                  <a className="lobby-cta primary" href="#create-room-form">
                    <Plus size={17} aria-hidden="true" />
                    Buat campaign
                  </a>
                  <a className="lobby-cta" href="#join-room-form">
                    <Users size={17} aria-hidden="true" />
                    Gabung room
                  </a>
                </div>
              </section>
            )}
          </article>

          <aside className="command-panel" aria-label="Panel AI-DM">
            <div className="round-heading">
              <div>
                <span className="eyebrow">Round 1</span>
                <h2>{roomResult ? 'Meja aktif' : 'Buat atau gabung room'}</h2>
                {roomResult ? (
                  <span
                    className={`ai-status ai-status-${aiDmState.paused ? 'paused' : aiDmState.turn_status}`}
                    role="status"
                  >
                    {aiStatusText}
                  </span>
                ) : null}
              </div>
              {roomResult ? (
                <div className="ai-dm-controls">
                  <button
                    className="icon-button"
                    type="button"
                    aria-label={aiDmState.paused ? 'Lanjutkan AI-DM' : 'Jeda AI-DM'}
                    title={isHost ? (aiDmState.paused ? 'Lanjutkan AI-DM' : 'Jeda AI-DM') : 'Hanya host yang bisa menjeda AI-DM'}
                    disabled={!isHost || busy}
                    onClick={() => void toggleAiPause()}
                  >
                    {aiDmState.paused ? <Play size={17} aria-hidden="true" /> : <Pause size={17} aria-hidden="true" />}
                  </button>
                  <button
                    className="icon-button"
                    type="button"
                    aria-label="Batalkan giliran AI-DM"
                    title={isHost ? 'Batalkan giliran AI-DM' : 'Hanya host yang bisa membatalkan giliran AI-DM'}
                    disabled={!isHost || busy || !aiTurnActive}
                    onClick={() => void cancelAiTurn()}
                  >
                    <Square size={15} aria-hidden="true" />
                  </button>
                </div>
              ) : (
                <button className="icon-button" type="button" aria-label="Pause AI-DM" disabled>
                  <Pause size={17} aria-hidden="true" />
                </button>
              )}
            </div>

            {roomResult ? (
              <section className="room-panel roguelite-panel" aria-labelledby="roguelite-title">
                <div className="roguelite-heading">
                  <div>
                    <span className="eyebrow">Roguelite run</span>
                    <h3 id="roguelite-title">
                      {activeRun ? `${activeRun.floor_template_id} · Floor ${activeRun.floor_number}` : 'Belum ada run'}
                    </h3>
                  </div>
                  <strong>{metaCurrency.balance} shard</strong>
                </div>

                {roomRecord?.owner_id === userId ? (
                  <div className="checkpoint-actions">
                    {!activeRun ? (
                      <button type="button" disabled={busy} onClick={() => void startRogueliteRun()}>Mulai run</button>
                    ) : (
                      <button type="button" disabled={busy} onClick={() => void clearRogueliteFloor()}>Clear floor</button>
                    )}
                    {activeRun ? (
                      <button type="button" disabled={busy} onClick={() => void proposeWipe()}>Simulasi wipe</button>
                    ) : null}
                  </div>
                ) : null}

                {wipeProposals.map((proposal) => (
                  <button
                    type="button"
                    className="snapshot-button wipe-proposal"
                    key={proposal.id}
                    disabled={busy || roomRecord?.owner_id !== userId}
                    onClick={() => void confirmWipe(proposal.id)}
                  >
                    <strong>AI-DM wipe proposal</strong>
                    <span>{proposal.reason}</span>
                    {roomRecord?.owner_id === userId ? <span>Konfirmasi host</span> : null}
                  </button>
                ))}

                {runFloorState ? (
                  <div className="floor-state">
                    <strong>{runFloorState.floor_template_id}</strong>
                    {runFloorState.gimmick_id ? <span>Gimmick: {runFloorState.gimmick_id}</span> : null}
                    {runFloorState.enemy_ids.length ? <span>Musuh: {runFloorState.enemy_ids.join(', ')}</span> : null}
                    {runFloorState.reward_ids.length ? (
                      <div className="loot-actions">
                        {runFloorState.reward_ids.map((lootId) => (
                          <button type="button" key={lootId} disabled={busy} onClick={() => void collectLoot(lootId, 'reward')}>
                            Ambil {lootId}
                          </button>
                        ))}
                      </div>
                    ) : null}
                    {runFloorState.shop_offer_ids.length ? (
                      <div className="loot-actions">
                        {runFloorState.shop_offer_ids.map((lootId) => (
                          <button type="button" key={lootId} disabled={busy || metaCurrency.balance < 1} onClick={() => void collectLoot(lootId, 'shop')}>
                            Beli {lootId} · 1 shard
                          </button>
                        ))}
                      </div>
                    ) : null}
                    {activeRun && activeRun.temporary_inventory.length ? (
                      <span>Inventory: {activeRun.temporary_inventory.join(', ')}</span>
                    ) : (
                      <span>Inventory: kosong</span>
                    )}
                  </div>
                ) : null}

                {hubUpgrades.map((upgrade) => (
                  <button
                    type="button"
                    className="snapshot-button hub-upgrade"
                    key={upgrade.id}
                    disabled={
                      busy ||
                      purchasedHubUpgrades.includes(upgrade.id) ||
                      metaCurrency.balance < upgrade.cost ||
                      roomRecord?.owner_id !== userId
                    }
                    onClick={() => void purchaseHubUpgrade(upgrade.id)}
                  >
                    <strong>{upgrade.name}</strong>
                    <span>{upgrade.description}</span>
                    <span>{purchasedHubUpgrades.includes(upgrade.id) ? 'Sudah dibeli' : `${upgrade.cost} shard`}</span>
                  </button>
                ))}
              </section>
            ) : null}

            {roomResult ? (
              <section className="room-panel combat-panel" aria-labelledby="combat-title">
                <div className="roguelite-heading">
                  <div>
                    <span className="eyebrow">Combat</span>
                    <h3 id="combat-title">{combatState ? `Ronde ${combatState.round}` : 'Belum ada combat'}</h3>
                  </div>
                  {combatState ? (
                    <span>
                      Giliran:{' '}
                      {(() => {
                        const active = combatEntries.find((entry) => entry.id === combatState.active_entry_id)
                        if (!active) return 'Giliran DM'
                        if (active.hidden && !isHost) return 'Giliran DM'
                        return active.display_name || 'Token'
                      })()}
                    </span>
                  ) : null}
                  {isHost ? (
                    <div className="checkpoint-actions">
                      {!combatState ? (
                        <button type="button" disabled={busy} onClick={() => void startCombat()}>Mulai combat</button>
                      ) : (
                        <button type="button" disabled={busy} onClick={() => void nextTurn()}>Next turn</button>
                      )}
                    </div>
                  ) : null}
                </div>

                {isHost && combatState ? (
                  <form
                    className="combat-add"
                    aria-label="Panel tambah token initiative"
                    onSubmit={(event) => {
                      event.preventDefault()
                      const form = event.currentTarget
                      const name = (form.elements.namedItem('name') as HTMLInputElement).value
                      const roll = Number((form.elements.namedItem('roll') as HTMLInputElement).value || 0)
                      const hidden = (form.elements.namedItem('hidden') as HTMLInputElement).checked
                      void addCombatEntry('npc', name, roll, hidden)
                      form.reset()
                    }}
                  >
                    <h4>Panel tambah token initiative</h4>
                    <label>Nama token<input name="name" placeholder="Nama token" required /></label>
                    <label>Initiative<input name="roll" type="number" placeholder="Initiative" /></label>
                    <label><input name="hidden" type="checkbox" /> Tersembunyi</label>
                    <button type="submit" disabled={busy}>Tambah token</button>
                  </form>
                ) : null}

                <ol className="combat-list">
                  {combatEntries
                    .slice()
                    .sort((a, b) => b.initiative_roll - a.initiative_roll)
                    .map((entry) => {
                      const isActive = combatState?.active_entry_id === entry.id
                      const visibleName = entry.hidden && !isHost ? 'Giliran DM' : entry.display_name || (entry.token_kind === 'dm' ? 'DM' : 'Token')
                      return (
                        <li key={entry.id} className={isActive ? 'active' : ''}>
                          <strong>{visibleName}</strong>
                          {(!entry.hidden || isHost) ? <span>Init {entry.initiative_roll}</span> : null}
                          {entry.hidden && !isHost ? null : entry.conditions.length ? <span>{entry.conditions.join(', ')}</span> : null}
                          {!entry.hidden || isHost ? (entry.dead ? <span>Mati</span> : null) : null}
                          {isHost ? (
                            <div className="combat-edit" aria-label="Editor inline HP/max HP/kondisi/Mati/Tersembunyi">
                              <label>Initiative<input
                                type="number"
                                aria-label="Initiative"
                                defaultValue={entry.initiative_roll}
                                onBlur={(event) => void updateCombatEntry(entry.id, Number(event.target.value || 0), entry.conditions.join(', '), entry.dead, entry.hidden)}
                              /></label>
                              <label>Kondisi<input
                                aria-label="Kondisi"
                                defaultValue={entry.conditions.join(', ')}
                                onBlur={(event) => void updateCombatEntry(entry.id, entry.initiative_roll, event.target.value, entry.dead, entry.hidden)}
                              /></label>
                              <label>
                                <input
                                  type="checkbox"
                                  defaultChecked={entry.dead}
                                  onChange={(event) => void updateCombatEntry(entry.id, entry.initiative_roll, entry.conditions.join(', '), event.target.checked, entry.hidden)}
                                />
                                Mati
                              </label>
                              <label>
                                <input
                                  type="checkbox"
                                  defaultChecked={entry.hidden}
                                  onChange={(event) => void updateCombatEntry(entry.id, entry.initiative_roll, entry.conditions.join(', '), entry.dead, event.target.checked)}
                                />
                                Tersembunyi
                              </label>
                              <button type="button" disabled={busy} onClick={() => void removeCombatEntry(entry.id)}>Hapus</button>
                            </div>
                          ) : null}
                        </li>
                      )
                    })}
                </ol>
              </section>
            ) : null}

            {roomResult ? (
              <DmControl
                roomId={roomResult.room_id}
                isHost={isHost}
                busy={busy}
                setBusy={setBusy}
                setAuthMessage={setAuthMessage}
                onRefresh={() => void reloadNpcs()}
                npcs={npcs.map((n) => ({ id: n.id, name: n.name, x: n.x, y: n.y }))}
                members={roomMembers.map((m) => ({ user_id: m.user_id, display_name: m.display_name }))}
              />
            ) : null}

            {roomResult ? (
              <section className="dice-panel" data-mobile-section="dice" aria-labelledby="dice-title">
                <div className="dice-heading">
                  <h3 id="dice-title"><Dices size={17} aria-hidden="true" /> Dice tray</h3>
                  <span>{diceQueue.length}/12</span>
                </div>
                <div className="dice-grid">
                  {['d4', 'd6', 'd8', 'd10', 'd12', 'd20', 'd100'].map((die) => (
                    <button type="button" key={die} disabled={diceQueue.length >= 12} onClick={() => addDie(die)}>{die}</button>
                  ))}
                </div>
                <div className="dice-modes">
                  {(['normal', 'advantage', 'disadvantage'] as const).map((mode) => (
                    <button
                      type="button"
                      className={diceMode === mode ? 'selected' : ''}
                      disabled={!(diceQueue.length === 1 && diceQueue[0] === 'd20') && mode !== 'normal'}
                      onClick={() => setDiceMode(mode)}
                      key={mode}
                    >
                      {mode === 'normal' ? 'Normal' : mode === 'advantage' ? 'Advantage' : 'Disadvantage'}
                    </button>
                  ))}
                </div>
                <label className="modifier-label">
                  Modifier
                  <input type="number" value={diceModifier} onChange={(event) => setDiceModifier(Number(event.target.value) || 0)} />
                </label>
                <div className="queue">
                  Antrean: {diceQueue.length ? diceQueue.join(' + ') : 'kosong'}{diceModifier ? ` ${diceModifier > 0 ? '+' : ''}${diceModifier}` : ''}
                </div>
                <div className="dice-actions">
                  <button type="button" onClick={() => { setDiceQueue([]); setDiceMode('normal'); setDiceModifier(0) }}>Hapus</button>
                  <button type="button" className="primary-button" disabled={busy || diceQueue.length === 0} onClick={() => void rollDice()}>Lempar</button>
                </div>
              </section>
            ) : null}

            {roomResult ? (
              <form className="room-panel ai-action-panel" data-mobile-section="action" onSubmit={runAiDmTurn}>
                <h3><Sparkles size={16} aria-hidden="true" /> Aksi ke AI-DM</h3>
                <label>
                  Deskripsi aksi
                  <textarea
                    value={aiAction}
                    onChange={(event) => setAiAction(event.target.value)}
                    placeholder="Aku mendekati pintu dan menyelidiki jejak..."
                    maxLength={500}
                    required
                  />
                </label>
                <button className="primary-button" type="submit" disabled={aiBusy || aiBlocked || !aiAction.trim()}>
                  {aiBusy
                    ? 'AI-DM sedang berjalan...'
                    : aiDmState.paused
                      ? 'AI-DM dijeda'
                      : aiTurnActive
                        ? 'Menunggu giliran AI-DM...'
                        : 'Resolve action'}
                </button>
                {aiMessage ? <p className="ai-message" role="status">{aiMessage}</p> : null}
              </form>
            ) : null}

            {roomResult && roomRecord?.owner_id === userId ? (
              <section className="room-panel checkpoint-panel" aria-labelledby="checkpoint-title">
                <h3 id="checkpoint-title">Checkpoint & Rollback</h3>
                <div className="checkpoint-actions">
                  <button type="button" disabled={busy} onClick={() => void createCheckpoint('manual')}>Manual</button>
                  <button type="button" disabled={busy} onClick={() => void createCheckpoint('round')}>Round</button>
                  <button type="button" disabled={busy} onClick={() => void createCheckpoint('encounter')}>Encounter</button>
                </div>
                {snapshots.length === 0 ? (
                  <p>Belum ada checkpoint.</p>
                ) : (
                  <div className="snapshot-list">
                    {snapshots.map((snapshot) => (
                      <button
                        type="button"
                        className="snapshot-button"
                        key={snapshot.id}
                        disabled={busy}
                        onClick={() => void restoreCheckpoint(snapshot.id)}
                      >
                        <strong>{snapshot.kind}</strong>
                        <span>Revision {snapshot.revision} · {new Date(snapshot.created_at).toLocaleTimeString('id-ID')}</span>
                      </button>
                    ))}
                  </div>
                )}
              </section>
            ) : null}

            <form className="room-panel" id="create-room-form" tabIndex={-1} onSubmit={createRoom}>
              <h3>Campaign baru</h3>
              <label>Nama campaign<input value={campaignName} onChange={(event) => setCampaignName(event.target.value)} required /></label>
              <label>Nama room<input value={roomName} onChange={(event) => setRoomName(event.target.value)} required /></label>
              <button className="primary-button" type="submit" disabled={busy}>Buat room</button>
            </form>

            <form className="room-panel" id="join-room-form" tabIndex={-1} onSubmit={joinRoom}>
              <h3>Gabung room</h3>
              <label>Room code<input value={roomCode} onChange={(event) => setRoomCode(event.target.value.toUpperCase())} maxLength={8} required /></label>
              <button className="secondary-button" type="submit" disabled={busy}>Gabung</button>
            </form>

            {roomResult ? (
              <section className="log-panel" data-mobile-section="log">
                <h3>Room aktif</h3>
                <p>Room ID: {roomResult.room_id}</p>
                <p>Room code: <strong>{roomResult.room_code}</strong></p>
                {isHost && roomMembers.some((member) => member.user_id !== userId) ? (
                  <div className="host-player-list">
                    <h4>Pemain</h4>
                    {roomMembers.filter((member) => member.user_id !== userId).map((member) => (
                      <div className="host-player-row" key={member.user_id}>
                        <span>{member.display_name}</span>
                        <button type="button" disabled={busy} onClick={() => void removeRoomMember(member)}>
                          Keluarkan
                        </button>
                      </div>
                    ))}
                  </div>
                ) : null}
              </section>
            ) : null}

            {roomResult ? (
              <section className="room-panel npc-panel" data-mobile-section="npc" aria-labelledby="npc-title">
                <div className="roguelite-heading">
                  <div>
                    <span className="eyebrow">NPC roster</span>
                    <h3 id="npc-title">NPC di lantai ini</h3>
                  </div>
                  <strong>{npcs.length} NPC</strong>
                </div>
                {npcs.length === 0 ? (
                  <p>Belum ada NPC yang muncul.</p>
                ) : (
                  <div className="npc-list">
                    {npcs.map((npc) => {
                      const visible = npc.revealed || npc.discovered
                      if (!isHost && !visible) return null
                      return (
                        <div className="npc-row" key={npc.id}>
                          <strong>{visible || isHost ? npc.name : 'Token tersembunyi'}</strong>
                          <span>
                            {visible || isHost ? `${npc.npc_type} · ${npc.disposition}` : 'Tersembunyi'}
                            {isHost ? ` · AC ${npc.ac} · HP ${npc.hp}/${npc.max_hp}` : ''}
                          </span>
                          <span>
                            {visible ? 'Terlihat party' : 'Tersembunyi'}
                            {isHost && npc.dead ? ' · Mati' : ''}
                            {isHost && npc.notes ? ` · ${npc.notes}` : ''}
                          </span>
                          {roomRecord?.owner_id === userId ? (
                            <button
                              type="button"
                              disabled={busy}
                              onClick={() => void toggleNpcReveal(npc)}
                            >
                              {visible ? 'Sembunyikan NPC' : 'Tampilkan NPC'}
                            </button>
                          ) : null}
                        </div>
                      )
                    })}
                  </div>
                )}
              </section>
            ) : null}

            {roomResult ? (
              <section className="log-panel" data-mobile-section="log" aria-live="polite">
                <h3>Round log</h3>
                {roundEvents.length === 0 ? (
                  <p>Belum ada lemparan atau aksi.</p>
                ) : (
                  roundEvents.map((event) => (
                    <p className="event-line" key={event.id}>
                      <strong>{String(event.payload.label || event.event_type)}</strong>
                      {typeof event.payload.detail === 'string' ? ` · ${event.payload.detail}` : ''}
                    </p>
                  ))
                )}
              </section>
            ) : null}

            {authMessage ? <p className="form-message" role="status">{authMessage}</p> : null}
          </aside>
        </section>
      )}
      {userId ? (
        <nav className="mobile-nav" aria-label="Navigasi mobile">
          <button type="button" className={mobilePanel === 'map' ? 'active' : ''} onClick={() => setMobilePanel('map')}>
            <MapIcon size={18} aria-hidden="true" />
            <span>Peta</span>
          </button>
          <button type="button" className={mobilePanel === 'party' ? 'active' : ''} onClick={() => setMobilePanel('party')}>
            <Users size={18} aria-hidden="true" />
            <span>Party</span>
          </button>
          <button type="button" className={mobilePanel === 'dice' ? 'active' : ''} onClick={() => setMobilePanel('dice')}>
            <Dices size={18} aria-hidden="true" />
            <span>Dadu</span>
          </button>
          <button type="button" className={mobilePanel === 'log' ? 'active' : ''} onClick={() => setMobilePanel('log')}>
            <ScrollText size={18} aria-hidden="true" />
            <span>Log</span>
          </button>
        </nav>
      ) : null}
      {diceAnimating ? (
        <div className="dice-stage" role="status" aria-live="polite" aria-label={`Hasil lemparan ${diceResult}`}>
          <div className="dice-shadow" />
          <div className="poly-die" key={diceResult}>
            <span>{diceResult}</span>
          </div>
          <small>Rerolling the threads of fate</small>
        </div>
      ) : null}
      {sheetOpen ? (
        <div className="sheet-backdrop" role="presentation" onMouseDown={() => setSheetOpen(false)}>
          <section
            className="character-sheet"
            role="dialog"
            aria-modal="true"
            aria-labelledby="character-sheet-title"
            onMouseDown={(event) => event.stopPropagation()}
          >
            <div className="sheet-heading">
              <div>
                <span className="eyebrow">Character sheet</span>
                <h2 id="character-sheet-title">{sheet.name || 'Character baru'}</h2>
              </div>
              <button className="icon-button" type="button" aria-label="Tutup character sheet" onClick={() => setSheetOpen(false)}>×</button>
            </div>
            <form onSubmit={saveSheet} className="sheet-form">
              <label>Nama character<input value={sheet.name} onChange={(event) => updateSheetField('name', event.target.value)} required /></label>
              <label>Kelas<input value={sheet.className} onChange={(event) => updateSheetField('className', event.target.value)} required /></label>
              <label>Level<input type="number" min="1" max="20" value={sheet.level} onChange={(event) => updateSheetField('level', Number(event.target.value))} /></label>
              <label>Spesies<input value={sheet.species} onChange={(event) => updateSheetField('species', event.target.value)} /></label>
              <label>HP saat ini<input type="number" min="0" value={sheet.hp} onChange={(event) => updateSheetField('hp', Number(event.target.value))} /></label>
              <label>HP maksimum<input type="number" min="1" value={sheet.maxHp} onChange={(event) => updateSheetField('maxHp', Number(event.target.value))} /></label>
              <label>Temp HP<input type="number" min="0" value={sheet.tempHp} onChange={(event) => updateSheetField('tempHp', Number(event.target.value))} /></label>
              <label>AC<input type="number" min="0" value={sheet.ac} onChange={(event) => updateSheetField('ac', Number(event.target.value))} /></label>
              <label>Initiative<input type="number" value={sheet.initiative} onChange={(event) => updateSheetField('initiative', Number(event.target.value))} /></label>
              <label>Speed<input type="number" min="0" value={sheet.speed} onChange={(event) => updateSheetField('speed', Number(event.target.value))} /></label>
              <label>Passive Perception<input type="number" min="0" value={sheet.passivePerception} onChange={(event) => updateSheetField('passivePerception', Number(event.target.value))} /></label>
              <button className="primary-button sheet-save" type="submit" disabled={busy}>Simpan character</button>
            </form>
          </section>
        </div>
      ) : null}
    </main>
  )
}

export default App

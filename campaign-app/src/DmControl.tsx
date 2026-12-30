import { useState } from 'react'
import { supabase } from './lib/supabase'

type Npc = { id: string; name: string; x: number; y: number }
type Member = { user_id: string; display_name: string }

type Props = {
  roomId: string
  isHost: boolean
  busy: boolean
  setBusy: (v: boolean) => void
  setAuthMessage: (v: string) => void
  onRefresh: () => void
  npcs?: Npc[]
  members?: Member[]
}

export function DmControl({ roomId, isHost, busy, setBusy, setAuthMessage, onRefresh, npcs = [], members = [] }: Props) {
  const [npcId, setNpcId] = useState('')
  const [deleteNpcId, setDeleteNpcId] = useState('')
  const [hpValue, setHpValue] = useState(0)
  const [enemyName, setEnemyName] = useState('')
  const [enemyAc, setEnemyAc] = useState(10)
  const [enemyHp, setEnemyHp] = useState(10)
  const [tokenKind, setTokenKind] = useState<'player' | 'npc'>('player')
  const [selectedTokenId, setSelectedTokenId] = useState('')
  const [tokenX, setTokenX] = useState(0)
  const [tokenY, setTokenY] = useState(0)

  if (!isHost) return null

  async function moveToken() {
    if (!supabase || !selectedTokenId) return
    setBusy(true)
    const { error } = await supabase.rpc('dm_move_token', {
      p_room_id: roomId,
      p_token_kind: tokenKind,
      p_token_id: selectedTokenId,
      p_x: tokenX,
      p_y: tokenY,
    })
    if (error) setAuthMessage(error.message)
    else onRefresh()
    setBusy(false)
  }

  async function updateHp() {
    if (!supabase || !npcId) return
    setBusy(true)
    const { error } = await supabase.rpc('dm_update_npc_hp', {
      p_npc_id: npcId,
      p_hp: hpValue,
    })
    if (error) setAuthMessage(error.message)
    else onRefresh()
    setBusy(false)
  }

  async function spawnEnemy() {
    if (!supabase || !enemyName) return
    setBusy(true)
    const { error } = await supabase.rpc('dm_spawn_enemy', {
      p_room_id: roomId,
      p_name: enemyName,
      p_ac: enemyAc,
      p_max_hp: enemyHp,
      p_disposition: 'hostile',
      p_notes: '',
    })
    if (error) setAuthMessage(error.message)
    else onRefresh()
    setBusy(false)
  }

  async function deleteEnemy() {
    if (!supabase || !deleteNpcId) return
    setBusy(true)
    const { error } = await supabase.rpc('dm_delete_enemy', {
      p_npc_id: deleteNpcId,
    })
    if (error) setAuthMessage(error.message)
    else {
      setDeleteNpcId('')
      onRefresh()
    }
    setBusy(false)
  }

  return (
    <section className="dm-control-panel" aria-labelledby="dm-control-title">
      <h3 id="dm-control-title">Kontrol DM</h3>

      <div className="dm-control-group">
        <h4>Gerakkan token (koordinat X/Y)</h4>
        <label>
          Jenis
          <select value={tokenKind} onChange={(e) => { setTokenKind(e.target.value as 'player' | 'npc'); setSelectedTokenId('') }}>
            <option value="player">Pemain</option>
            <option value="npc">Musuh/NPC</option>
          </select>
        </label>
        <label>
          Token
          <select value={selectedTokenId} onChange={(e) => setSelectedTokenId(e.target.value)}>
            <option value="">Pilih token...</option>
            {tokenKind === 'player'
              ? members.map((m) => (
                  <option key={m.user_id} value={m.user_id}>{m.display_name}</option>
                ))
              : npcs.map((n) => (
                  <option key={n.id} value={n.id}>{n.name}</option>
                ))}
          </select>
        </label>
        <label>
          X
          <input type="number" min={0} max={11} value={tokenX} onChange={(e) => setTokenX(Number(e.target.value))} />
        </label>
        <label>
          Y
          <input type="number" min={0} max={7} value={tokenY} onChange={(e) => setTokenY(Number(e.target.value))} />
        </label>
        <button type="button" disabled={busy || !selectedTokenId} onClick={() => void moveToken()}>Gerakkan</button>
      </div>

      <div className="dm-control-group">
        <h4>Editor HP NPC (HP 0 menandai mati)</h4>
        <label>
          NPC
          <select value={npcId} onChange={(e) => setNpcId(e.target.value)}>
            <option value="">Pilih NPC...</option>
            {npcs.map((n) => (
              <option key={n.id} value={n.id}>{n.name}</option>
            ))}
          </select>
        </label>
        <label>
          HP
          <input type="number" min={0} value={hpValue} onChange={(e) => setHpValue(Number(e.target.value))} />
        </label>
        <button type="button" disabled={busy} onClick={() => void updateHp()}>Ubah HP</button>
      </div>

      <div className="dm-control-group">
        <h4>Tambah musuh</h4>
        <label>
          Nama
          <input value={enemyName} onChange={(e) => setEnemyName(e.target.value)} placeholder="Nama musuh" />
        </label>
        <label>
          AC
          <input type="number" min={1} max={40} value={enemyAc} onChange={(e) => setEnemyAc(Number(e.target.value))} />
        </label>
        <label>
          HP
          <input type="number" min={1} max={999} value={enemyHp} onChange={(e) => setEnemyHp(Number(e.target.value))} />
        </label>
        <button type="button" disabled={busy} onClick={() => void spawnEnemy()}>Tambah</button>
      </div>

      <div className="dm-control-group">
        <h4>Hapus musuh</h4>
        <label>
          Musuh
          <select value={deleteNpcId} onChange={(e) => setDeleteNpcId(e.target.value)}>
            <option value="">Pilih musuh...</option>
            {npcs.map((n) => (
              <option key={n.id} value={n.id}>{n.name}</option>
            ))}
          </select>
        </label>
        <button type="button" disabled={busy || !deleteNpcId} onClick={() => void deleteEnemy()}>Hapus</button>
      </div>
    </section>
  )
}
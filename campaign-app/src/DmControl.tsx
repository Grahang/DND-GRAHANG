import { useState } from 'react'
import { supabase } from './lib/supabase'

type Props = {
  roomId: string
  isHost: boolean
  busy: boolean
  setBusy: (v: boolean) => void
  setAuthMessage: (v: string) => void
  onRefresh: () => void
}

export function DmControl({ roomId, isHost, busy, setBusy, setAuthMessage, onRefresh }: Props) {
  const [npcId, setNpcId] = useState('')
  const [hpValue, setHpValue] = useState(0)
  const [enemyName, setEnemyName] = useState('')
  const [enemyAc, setEnemyAc] = useState(10)
  const [enemyHp, setEnemyHp] = useState(10)
  const [tokenKind, setTokenKind] = useState<'player' | 'npc'>('player')
  const [tokenId, setTokenId] = useState('')
  const [tokenX, setTokenX] = useState(0)
  const [tokenY, setTokenY] = useState(0)

  if (!isHost) return null

  async function moveToken() {
    if (!supabase || !tokenId) return
    setBusy(true)
    const { error } = await supabase.rpc('dm_move_token', {
      p_room_id: roomId,
      p_token_kind: tokenKind,
      p_token_id: tokenId,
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

  return (
    <section className="dm-control-panel" aria-labelledby="dm-control-title">
      <h3 id="dm-control-title">Kontrol DM</h3>

      <div className="dm-control-group">
        <h4>Gerakkan token</h4>
        <label>
          Jenis
          <select value={tokenKind} onChange={(e) => setTokenKind(e.target.value as 'player' | 'npc')}>
            <option value="player">Pemain</option>
            <option value="npc">Musuh/NPC</option>
          </select>
        </label>
        <label>
          ID token
          <input value={tokenId} onChange={(e) => setTokenId(e.target.value)} placeholder="UUID token" />
        </label>
        <label>
          X
          <input type="number" min={0} max={11} value={tokenX} onChange={(e) => setTokenX(Number(e.target.value))} />
        </label>
        <label>
          Y
          <input type="number" min={0} max={7} value={tokenY} onChange={(e) => setTokenY(Number(e.target.value))} />
        </label>
        <button type="button" disabled={busy} onClick={() => void moveToken()}>Gerakkan</button>
      </div>

      <div className="dm-control-group">
        <h4>Ubah HP NPC</h4>
        <label>
          ID NPC
          <input value={npcId} onChange={(e) => setNpcId(e.target.value)} placeholder="UUID NPC" />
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
    </section>
  )
}
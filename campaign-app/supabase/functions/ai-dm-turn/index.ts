import { createClient } from "npm:@supabase/supabase-js@2"

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
}

type AiNpcProposal = {
  name?: string
  type?: string
  ac?: number
  hp?: number
  max_hp?: number
  x?: number
  y?: number
  disposition?: string
  notes?: string
  discovered?: boolean
}

type AiAction = {
  type: "narration" | "dice" | "story" | "floor" | "npc"
  narration?: string
  dice?: string[]
  modifier?: number
  mode?: "normal" | "advantage" | "disadvantage"
  story?: string
  floor_template_id?: string
  gimmick_id?: string
  enemy_ids?: string[]
  reward_ids?: string[]
  shop_offer_ids?: string[]
  npcs?: AiNpcProposal[]
}

class HttpError extends Error {
  status: number
  code: string

  constructor(status: number, code: string, message: string) {
    super(message)
    this.status = status
    this.code = code
  }
}

const UUID_PATTERN =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i

async function requestGemini(
  apiKey: string,
  systemPrompt: string,
  contextJson: string,
): Promise<string> {
  const response = await fetch(
    "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash-lite:generateContent",
    {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "x-goog-api-key": apiKey,
      },
      body: JSON.stringify({
        systemInstruction: { parts: [{ text: systemPrompt }] },
        contents: [{
          role: "user",
          parts: [{ text: contextJson }],
        }],
        generationConfig: {
          responseMimeType: "application/json",
          temperature: 0.8,
          maxOutputTokens: 700,
        },
      }),
      signal: AbortSignal.timeout(20_000),
    },
  )

  if (!response.ok) {
    const responseText = await response.text()
    throw new Error(`Gemini request failed: ${response.status} ${responseText}`)
  }

  const geminiData = await response.json()
  const rawText = geminiData.candidates?.[0]?.content?.parts?.[0]?.text
  if (!rawText) throw new Error("Gemini returned no content")
  return rawText
}

async function requestOpenRouter(
  apiKey: string,
  model: string,
  systemPrompt: string,
  contextJson: string,
): Promise<string> {
  const response = await fetch("https://openrouter.ai/api/v1/chat/completions", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      Authorization: `Bearer ${apiKey}`,
      "X-Title": "Grahang Campaign",
    },
    body: JSON.stringify({
      model,
      messages: [
        { role: "system", content: systemPrompt },
        { role: "user", content: contextJson },
      ],
      temperature: 0.8,
      max_tokens: 700,
    }),
    signal: AbortSignal.timeout(20_000),
  })

  if (!response.ok) {
    const responseText = await response.text()
    throw new Error(`OpenRouter request failed: ${response.status} ${responseText}`)
  }

  const openRouterData = await response.json()
  const rawText = openRouterData.choices?.[0]?.message?.content
  if (!rawText) throw new Error("OpenRouter returned no content")
  return rawText
}

function parseAiAction(rawText: string): AiAction {
  let cleaned = String(rawText).trim()
  if (cleaned.startsWith("```")) {
    cleaned = cleaned.replace(/^```(?:json)?\s*/i, "").replace(/```\s*$/, "").trim()
  }

  let action: AiAction
  try {
    action = JSON.parse(cleaned)
  } catch {
    const start = cleaned.indexOf("{")
    const end = cleaned.lastIndexOf("}")
    if (start === -1 || end <= start) throw new Error("AI returned invalid JSON")
    try {
      action = JSON.parse(cleaned.slice(start, end + 1))
    } catch {
      throw new Error("AI returned invalid JSON")
    }
  }

  if (!["narration", "dice", "story", "floor", "npc"].includes(action.type)) {
    throw new Error("AI action is not allowed")
  }
  return action
}

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders })
  }

  let supabase: ReturnType<typeof createClient> | null = null
  let roomId = ""
  let requestId = ""
  let turnStarted = false
  let turnFinished = false

  try {
    const supabaseUrl = Deno.env.get("SUPABASE_URL")
    const publishableKey = Deno.env.get("SUPABASE_ANON_KEY")
    const geminiKey = Deno.env.get("GEMINI_API_KEY")
    const openRouterKey = Deno.env.get("OPENROUTER_API_KEY")
    const openRouterModel = Deno.env.get("OPENROUTER_MODEL") || "openrouter/free"

    if (!supabaseUrl || !publishableKey) {
      throw new Error("Supabase function environment is incomplete")
    }
    if (!geminiKey && !openRouterKey) {
      throw new Error("AI provider is not configured: set GEMINI_API_KEY or OPENROUTER_API_KEY")
    }

    const authHeader = request.headers.get("Authorization")
    if (!authHeader) throw new Error("Authentication required")

    const client = createClient(supabaseUrl, publishableKey, {
      global: { headers: { Authorization: authHeader } },
    })
    supabase = client

    const {
      data: { user },
      error: userError,
    } = await client.auth.getUser()
    if (userError || !user) throw new Error("Authentication required")

    const body = await request.json()
    roomId = String(body.room_id || "")
    const playerAction = String(body.action || "").trim()
    if (!roomId) throw new Error("room_id is required")
    if (!playerAction) throw new Error("Player action is required")
    requestId = UUID_PATTERN.test(String(body.request_id || ""))
      ? String(body.request_id)
      : crypto.randomUUID()

    const { data: member, error: memberError } = await client
      .from("room_members")
      .select("role")
      .eq("room_id", roomId)
      .eq("user_id", user.id)
      .is("left_at", null)
      .maybeSingle()
    if (memberError || !member) throw new Error("Not an active room member")

    const begin = await client.rpc("begin_ai_dm_turn", {
      p_room_id: roomId,
      p_request_id: requestId,
    })
    if (begin.error) {
      const message = begin.error.message
      if (message.includes("paused")) {
        throw new HttpError(409, "ai_paused", message)
      }
      if (message.includes("already active")) {
        throw new HttpError(409, "ai_turn_active", message)
      }
      throw new HttpError(400, "ai_turn_error", message)
    }
    turnStarted = true

    const [{ data: room }, { data: characters }, { data: recentEvents }, { data: run }, { data: floors }, { data: gimmicks }, { data: enemies }, { data: loot }, { data: roomNpcs }] =
      await Promise.all([
        client
          .from("rooms")
          .select("id,name,state,revision")
          .eq("id", roomId)
          .single(),
        client
          .from("characters")
          .select("owner_id,name,sheet")
          .eq("room_id", roomId),
        client
          .from("campaign_events")
          .select("event_type,payload,created_at")
          .eq("room_id", roomId)
          .order("created_at", { ascending: false })
          .limit(12),
        client
          .from("campaign_runs")
          .select("id,status,floor_number,floor_template_id")
          .eq("room_id", roomId)
          .eq("status", "active")
          .order("started_at", { ascending: false })
          .limit(1)
          .maybeSingle(),
        client.from("floor_templates").select("id,name,boss,description").eq("enabled", true),
        client.from("gimmick_definitions").select("id,name,description,effect").eq("enabled", true),
        client.from("enemy_definitions").select("id,name,ac,hp,threat").eq("enabled", true),
        client.from("loot_definitions").select("id,name,kind,rarity,effect").eq("enabled", true),
        client.from("room_npcs").select("name,npc_type,disposition,revealed,discovered").eq("room_id", roomId),
      ])

    if (!room) throw new Error("Room not found")

    const systemPrompt = `You are the Dungeon Master for a D&D 5.5e campaign.
Return only valid JSON. You cannot decide player character identity or player names.
Choose an allowed action:
- {"type":"narration","narration":"..."}
- {"type":"story","story":"...","narration":"..."}
- {"type":"dice","dice":["d20"],"modifier":0,"mode":"normal","narration":"..."}
- {"type":"floor","floor_template_id":"floor_1","gimmick_id":"alarm_chain","enemy_ids":["dock_ruffian"],"reward_ids":["smuggler_band"],"shop_offer_ids":["salt_ward"],"narration":"..."}
- {"type":"npc","npcs":[{"name":"Kapten Pelabuhan","type":"humanoid","ac":13,"hp":22,"max_hp":22,"x":5,"y":3,"disposition":"neutral","discovered":false,"notes":"..."}],"narration":"..."}
Allowed dice: d4,d6,d8,d10,d12,d20,d100.
Floor, gimmick, enemy, reward, and shop IDs must come exactly from the catalog in the request.
For npc actions: 1 to 8 NPCs, type in creature/humanoid/ally/enemy/boss/neutral, disposition in friendly/neutral/hostile, x 0-11, y 0-7, ac 1-40, max_hp 1-999. Set discovered=true only when the party has already met the NPC.
At most 12 dice. Advantage/disadvantage only with exactly one d20.
Keep narration concise, immersive, and in Indonesian.
Do not include markdown or text outside JSON.`

    const context = {
      room: { name: room.name, state: room.state, revision: room.revision },
      characters: characters ?? [],
      recent_events: recentEvents ?? [],
      player_action: playerAction,
      roguelite: {
        run: run ?? null,
        floors: floors ?? [],
        gimmicks: gimmicks ?? [],
        enemies: enemies ?? [],
        loot: loot ?? [],
        npcs: roomNpcs ?? [],
      },
    }

    const contextJson = JSON.stringify(context)
    const providers: Array<{ name: string; run: () => Promise<string> }> = []
    if (geminiKey) {
      providers.push({
        name: "gemini",
        run: () => requestGemini(geminiKey, systemPrompt, contextJson),
      })
    }
    if (openRouterKey) {
      providers.push({
        name: "openrouter",
        run: () => requestOpenRouter(openRouterKey, openRouterModel, systemPrompt, contextJson),
      })
    }

    let action: AiAction | null = null
    let lastError: unknown = null
    const failures: string[] = []
    for (const provider of providers) {
      try {
        const rawText = await provider.run()
        action = parseAiAction(rawText)
        break
      } catch (providerError) {
        lastError = providerError
        failures.push(
          `${provider.name}: ${providerError instanceof Error ? providerError.message : "unknown error"}`,
        )
      }
    }

    if (!action) {
      console.error(`AI-DM providers failed: ${failures.join(" | ")}`)
      if (
        providers.length === 1 &&
        lastError instanceof Error &&
        (lastError.name === "TimeoutError" || lastError.name === "AbortError")
      ) {
        throw lastError
      }
      throw new HttpError(502, "ai_unavailable", "AI-DM sedang sibuk atau kuota habis. Coba lagi sebentar.")
    }

    let rollTotal: number | null = null
    let npcNames: string[] = []
    if (action.type === "dice") {
      const dice = Array.isArray(action.dice) ? action.dice.slice(0, 12) : []
      const allowedDice = new Set(["d4", "d6", "d8", "d10", "d12", "d20", "d100"])
      if (dice.length === 0 || dice.some((die) => !allowedDice.has(die))) {
        throw new Error("AI dice action is invalid")
      }

      const exactlyOneD20 = dice.length === 1 && dice[0] === "d20"
      const mode = exactlyOneD20 && action.mode
        ? action.mode
        : "normal"
      const modifier = Number.isInteger(action.modifier) ? action.modifier ?? 0 : 0

      const { data, error } = await client.rpc("roll_room_dice", {
        p_room_id: roomId,
        p_dice: dice,
        p_modifier: modifier,
        p_mode: mode,
        p_ai_request_id: requestId,
      })
      if (error) throw new Error(error.message)
      rollTotal = Number(data)
    }

    if (action.type === "floor") {
      if (!run) throw new Error("No active roguelite run")
      const enemyIds = Array.isArray(action.enemy_ids) ? action.enemy_ids.slice(0, 7) : []
      const rewardIds = Array.isArray(action.reward_ids) ? action.reward_ids.slice(0, 4) : []
      const shopOfferIds = Array.isArray(action.shop_offer_ids) ? action.shop_offer_ids.slice(0, 6) : []
      const floorTemplateId = String(action.floor_template_id || "")
      const gimmickId = action.gimmick_id ? String(action.gimmick_id) : null
      const { error } = await client.rpc("apply_ai_floor", {
        p_run_id: run.id,
        p_floor_template_id: floorTemplateId,
        p_gimmick_id: gimmickId,
        p_enemy_ids: enemyIds,
        p_reward_ids: rewardIds,
        p_shop_offer_ids: shopOfferIds,
        p_narration: action.narration || action.story || "AI-DM menyiapkan lantai.",
        p_ai_request_id: requestId,
      })
      if (error) throw new Error(error.message)
    }

    if (action.type === "npc") {
      const npcProposals = Array.isArray(action.npcs) ? action.npcs.slice(0, 8) : []
      if (npcProposals.length === 0) {
        throw new Error("AI npc action is invalid")
      }
      const { error } = await client.rpc("apply_ai_npcs", {
        p_room_id: roomId,
        p_npcs: npcProposals,
        p_ai_request_id: requestId,
      })
      if (error) throw new Error(error.message)
      npcNames = npcProposals
        .map((npc) => String(npc.name || "").trim())
        .filter(Boolean)
    }

    const narration = action.narration || action.story || "AI-DM menunggu keputusan party."
    const complete = await client.rpc("complete_ai_dm_turn", {
      p_room_id: roomId,
      p_request_id: requestId,
      p_payload: {
        label: "AI-Dungeon Master",
        detail: narration,
        action: action.type,
        roll_total: rollTotal,
        npcs: npcNames,
        player_action: playerAction,
      },
    })
    if (complete.error) {
      if (complete.error.message.includes("cancelled")) {
        throw new HttpError(409, "ai_cancelled", complete.error.message)
      }
      throw new Error(complete.error.message)
    }
    turnFinished = true

    return Response.json({
      narration,
      action: action.type,
      roll_total: rollTotal,
      npcs: npcNames,
    }, { headers: corsHeaders })
  } catch (error) {
    const isTimeout = error instanceof Error &&
      (error.name === "TimeoutError" || error.name === "AbortError")

    if (supabase && turnStarted && !turnFinished) {
      const outcome = isTimeout
        ? "timeout"
        : error instanceof HttpError && error.code === "ai_cancelled"
          ? "cancelled"
          : "error"
      try {
        await supabase.rpc("finish_ai_dm_turn", {
          p_room_id: roomId,
          p_request_id: requestId,
          p_outcome: outcome,
        })
      } catch {
        // Cleanup failure is safe: stale turns expire after 60 seconds.
      }
    }

    if (isTimeout) {
      return Response.json(
        { error: "AI-DM tidak merespons tepat waktu.", code: "ai_timeout" },
        { status: 504, headers: corsHeaders },
      )
    }

    if (error instanceof HttpError) {
      return Response.json(
        { error: error.message, code: error.code },
        { status: error.status, headers: corsHeaders },
      )
    }

    const message = error instanceof Error ? error.message : "Unknown AI-DM error"
    const cancelled = message.includes("cancelled")
    return Response.json(
      {
        error: message,
        code: cancelled ? "ai_cancelled" : "ai_error",
      },
      { status: cancelled ? 409 : 400, headers: corsHeaders },
    )
  }
})

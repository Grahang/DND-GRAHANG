import { createClient } from "npm:@supabase/supabase-js@2"

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
}

type AiAction = {
  type: "narration" | "dice" | "story" | "floor"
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
}

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders })
  }

  try {
    const supabaseUrl = Deno.env.get("SUPABASE_URL")
    const publishableKey = Deno.env.get("SUPABASE_ANON_KEY")
    const geminiKey = Deno.env.get("GEMINI_API_KEY")

    if (!supabaseUrl || !publishableKey) {
      throw new Error("Supabase function environment is incomplete")
    }
    if (!geminiKey) {
      throw new Error("GEMINI_API_KEY is not configured")
    }

    const authHeader = request.headers.get("Authorization")
    if (!authHeader) throw new Error("Authentication required")

    const supabase = createClient(supabaseUrl, publishableKey, {
      global: { headers: { Authorization: authHeader } },
    })

    const {
      data: { user },
      error: userError,
    } = await supabase.auth.getUser()
    if (userError || !user) throw new Error("Authentication required")

    const body = await request.json()
    const roomId = String(body.room_id || "")
    const playerAction = String(body.action || "").trim()
    if (!roomId) throw new Error("room_id is required")
    if (!playerAction) throw new Error("Player action is required")

    const { data: member, error: memberError } = await supabase
      .from("room_members")
      .select("role")
      .eq("room_id", roomId)
      .eq("user_id", user.id)
      .is("left_at", null)
      .maybeSingle()
    if (memberError || !member) throw new Error("Not an active room member")

    const [{ data: room }, { data: characters }, { data: recentEvents }, { data: run }, { data: floors }, { data: gimmicks }, { data: enemies }, { data: loot }] =
      await Promise.all([
        supabase
          .from("rooms")
          .select("id,name,state,revision")
          .eq("id", roomId)
          .single(),
        supabase
          .from("characters")
          .select("owner_id,name,sheet")
          .eq("room_id", roomId),
        supabase
          .from("campaign_events")
          .select("event_type,payload,created_at")
          .eq("room_id", roomId)
          .order("created_at", { ascending: false })
          .limit(12),
        supabase
          .from("campaign_runs")
          .select("id,status,floor_number,floor_template_id")
          .eq("room_id", roomId)
          .eq("status", "active")
          .order("started_at", { ascending: false })
          .limit(1)
          .maybeSingle(),
        supabase.from("floor_templates").select("id,name,boss,description").eq("enabled", true),
        supabase.from("gimmick_definitions").select("id,name,description,effect").eq("enabled", true),
        supabase.from("enemy_definitions").select("id,name,ac,hp,threat").eq("enabled", true),
        supabase.from("loot_definitions").select("id,name,kind,rarity,effect").eq("enabled", true),
      ])

    if (!room) throw new Error("Room not found")

    const systemPrompt = `You are the Dungeon Master for a D&D 5.5e campaign.
Return only valid JSON. You cannot decide player character identity or player names.
Choose an allowed action:
- {"type":"narration","narration":"..."}
- {"type":"story","story":"...","narration":"..."}
- {"type":"dice","dice":["d20"],"modifier":0,"mode":"normal","narration":"..."}
- {"type":"floor","floor_template_id":"floor_1","gimmick_id":"alarm_chain","enemy_ids":["dock_ruffian"],"reward_ids":["smuggler_band"],"shop_offer_ids":["salt_ward"],"narration":"..."}
Allowed dice: d4,d6,d8,d10,d12,d20,d100.
Floor, gimmick, enemy, reward, and shop IDs must come exactly from the catalog in the request.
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
      },
    }

    const geminiResponse = await fetch(
      "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash-lite:generateContent",
      {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          "x-goog-api-key": geminiKey,
        },
        body: JSON.stringify({
          systemInstruction: { parts: [{ text: systemPrompt }] },
          contents: [{
            role: "user",
            parts: [{ text: JSON.stringify(context) }],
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

    if (!geminiResponse.ok) {
      const responseText = await geminiResponse.text()
      throw new Error(`Gemini request failed: ${geminiResponse.status} ${responseText}`)
    }

    const geminiData = await geminiResponse.json()
    const rawText = geminiData.candidates?.[0]?.content?.parts?.[0]?.text
    if (!rawText) throw new Error("Gemini returned no content")

    let action: AiAction
    try {
      action = JSON.parse(rawText)
    } catch {
      throw new Error("Gemini returned invalid JSON")
    }

    if (!["narration", "dice", "story", "floor"].includes(action.type)) {
      throw new Error("Gemini action is not allowed")
    }

    let rollTotal: number | null = null
    if (action.type === "dice") {
      const dice = Array.isArray(action.dice) ? action.dice.slice(0, 12) : []
      const allowedDice = new Set(["d4", "d6", "d8", "d10", "d12", "d20", "d100"])
      if (dice.length === 0 || dice.some((die) => !allowedDice.has(die))) {
        throw new Error("Gemini dice action is invalid")
      }

      const exactlyOneD20 = dice.length === 1 && dice[0] === "d20"
      const mode = exactlyOneD20 && action.mode
        ? action.mode
        : "normal"
      const modifier = Number.isInteger(action.modifier) ? action.modifier ?? 0 : 0

      const { data, error } = await supabase.rpc("roll_room_dice", {
        p_room_id: roomId,
        p_dice: dice,
        p_modifier: modifier,
        p_mode: mode,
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
      const { error } = await supabase.rpc("apply_ai_floor", {
        p_run_id: run.id,
        p_floor_template_id: floorTemplateId,
        p_gimmick_id: gimmickId,
        p_enemy_ids: enemyIds,
        p_reward_ids: rewardIds,
        p_shop_offer_ids: shopOfferIds,
        p_narration: action.narration || action.story || "AI-DM menyiapkan lantai.",
      })
      if (error) throw new Error(error.message)
    }

    const narration = action.narration || action.story || "AI-DM menunggu keputusan party."
    await supabase.from("campaign_events").insert({
      room_id: roomId,
      revision: room.revision + 1,
      event_type: "ai.dm_turn",
      payload: {
        label: "AI-Dungeon Master",
        detail: narration,
        action: action.type,
        roll_total: rollTotal,
        player_action: playerAction,
      },
      actor_id: user.id,
    })

    return Response.json({
      narration,
      action: action.type,
      roll_total: rollTotal,
    }, { headers: corsHeaders })
  } catch (error) {
    return Response.json(
      { error: error instanceof Error ? error.message : "Unknown AI-DM error" },
      { status: 400, headers: corsHeaders },
    )
  }
})

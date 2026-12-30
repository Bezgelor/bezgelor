defmodule BezgelorWorld.Scripts.ProtogamesAcademy.SuperInvulnotron do
  @moduledoc """
  Super-Invulnotron (objective 4499; Creature2 68096 / 71209): the encounter block in `protogames-academy.json` (his
  frontal cones Smash 77033 and Swipe 77034 as his swings; health, phases) plus his shields and his Botherbots. He
  appears out of combat when his ready circle fills and waits for a pull (the map script's `@pulled`). Research:
  `docs/dungeons/protogames-academy.md`.

  From a tester's account of the live fight (2026-12-10):

    * no shield from the pull. When his health reaches 75% (phase 2), 50% (phase 3) and 25% (phase 4) he takes his
      Super ProtoShield (77001: no damage) and one Energized Generator (68062), a pillar, appears: for the first two
      in one of the room's quadrants (`extra.pillars.quadrants`: NE, SE, SW as a tester marked them, none at the front;
      chosen at random, never one used before), for
      the last in the middle (`extra.pillars.middle`). A line runs from him to each pillar while it stands (`@beam`);
      a pillar that has not gone off stays, its line too, until he dies or the group wipes;
    * the tank brings him to the pillar. Its Electrical Field (78985, an 8 m circle, held on by
      `Scripts.ProtogamesAcademy.Generator`) sets off Electro Pulse (76981, Pillar Explosion) on him alone (its Proxy
      row's target prerequisite 36882: the target is Super-Invulnotron), which takes his shield aura away and shows
      the explosion; the pillar goes 200 ms later (76981's DespawnUnit row), the shield is broken and he has his
      Moment of Opportunity (77002, `extra.moo_ms`). The client's chain names Explosion 77139 as the spell that
      proxies 77002 onto its caster; the script casts 77002 itself. Players do not destroy the pillar: it takes no
      damage and no spell takes it as a target;
    * no shield begins during his Moment of Opportunity: a step he is taken past during it waits for its end. A step
      he is taken past while unshielded with a lower one also reached gives no shield of its own, but its pillar
      still comes with the next: from 75% to under 25% at once, one shield and two pillars, a quadrant and the
      middle, either of which breaks it; only that one goes (a tester's reference video, 2026-12-10);
    * two Botherbots (`extra.bots`, `first_count`) arrive as his health reaches `bots.first_below` percent (normal: 90,
      seven retail recordings, 2015-08-31 to 2017-07-14) or, where the data gives none, `bots.first_ms` into the fight
      (veteran: 10 s, a guess), and three more (`count`) as each Moment of Opportunity ends, at the room's walls; they
      stay (a tester on retail footage, 2026-12-12: two at the start, three with each later wave). The first wave
      shows "DANGER! Botherbot defensive measures enabled!" (635016, `extra.texts.first_bots`) in the client's urgent
      story panel, and Phineas (`extra.lines.speaker`) says
      `lines.first_bots` (642042); each later wave shows "More Botherbots arrive to make your life miserable!" (635017,
      `texts.more_bots`).

  The Botherbots attack nobody (`Scripts.ProtogamesAcademy.Botherbot`): each holds Smashy on, a 6 m circle that hurts
  whoever is in it, and runs straight about the room (`extra.room`), bouncing off its walls (`BezgelorCore.Arena`),
  steered from here: first toward a random point of the room, then a run to the wall, then the next, mirrored,
  from where it stands. At `bots.speed`, 10 m/s: their model's run speed (Creature2ModelInfo 22, runLand).

  A wipe or his death takes the pillar and the Botherbots away (the JSON's `on_reset` / `on_death`).

  Signals to the map script: `boss_engaged` / `boss_reset` / `boss_down` (the JSON's) and `shield_broken`.

  The safety net (designed, `docs/design/designed-values.md`): only the pillar's explosion on him lifts the shield, so a
  pillar that leaves any other way (a DespawnUnit, a spawn that never came) would leave him shielded until a wipe.
  While shielded he looks every `shield_watch_ms` (2 s) whether his pillar still stands; once none does and the
  shield has been up `shield_safety_ms` (10 s), it breaks as if the pillar had gone off. While a pillar stands the
  shield holds, so waiting never ends it.
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorCore.Arena
  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Script.{Context, Encounter}

  @shield 77_001
  @moo 77_002
  @generators [68_062]
  @watch_ms 2_000
  @safety_ms 10_000
  @moo_ms 10_000
  @first_bots_ms 10_000
  # The pillar goes this long after it went off on him: Pillar Explosion's DespawnUnit row (76981, delayTime 200,
  # derived). Longer, and its field, held on every 500 ms, set the explosion off again (a tester saw three in 1.5 s).
  @explosion_ms 200
  # Explosion (Pillar - Damage): its hit on the players as the pillar goes off on him
  @pillar_damage 77_139
  # The line from him to each of his pillars: "[UPJ] Room 3 - Boss - Energy Bolt" (79016), a Fluff of this dungeon whose
  # client missile (Spell4ClientMissile 11401) is the gold shock beam Shock_Beam_GLD, from the caster's CHESTCTR
  # (ModelAttachment 46) to the target's FX_MISC01 (21) (guess: no row of this fight draws a line; a tester saw a yellow, electric one
  # reaching the pillar's top).
  @beam 79_016
  # (the Botherbot's Smashy has a 2 s cast: it runs once its circle is up)
  @smashy_ms 2_000
  @min_leg_ms 100
  @quadrants ~w(NE NW SE SW)

  @impl true
  def on_load(ctx), do: Encounter.chain(super(ctx), ctx, fn ctx -> {[], Map.merge(state(ctx), fresh())} end)

  # `step`: the last health step (1: 75%, 2: 50%, 3: 25%) he has had his shield for or been taken past.
  # `used`: the quadrants his pillars have stood in.
  defp fresh, do: %{shield: false, shields: 0, step: 0, moo: false, waves: 0, used: [], bots: %{}}

  # The pull: the first Botherbots `bots.first_ms` later, unless his health brings them (`first_bots/1`).
  @impl true
  def on_enter_combat(target, ctx) do
    Encounter.chain(super(target, ctx), ctx, fn ctx ->
      timer = if first_below(ctx), do: [], else: [{:timer, :first_bots, num_ms(bots(ctx)["first_ms"], @first_bots_ms)}]
      {[{:cancel_timer, :first_bots} | timer], state(ctx)}
    end)
  end

  @impl true
  def on_damaged(attacker, amount, ctx) do
    super(attacker, amount, ctx) |> Encounter.chain(ctx, &first_bots/1) |> Encounter.chain(ctx, &next_shield/1)
  end

  # A pillar went off on him (`Scripts.ProtogamesAcademy.Generator`, its guid): the shield is broken, and that pillar
  # goes. Any other stays, his line to it too (a tester's reference video, 2026-12-10).
  @impl true
  def on_signal(:generator_down, pillar, ctx) do
    s = state(ctx)

    if s.shield and s.phase != nil,
      do: break_shield(s, ctx, "generator down", @explosion_ms, pillar),
      else: :ok
  end

  def on_signal(name, data, ctx), do: super(name, data, ctx)

  @impl true
  def on_timer(:first_bots, _data, ctx) do
    s = state(ctx)
    if s.phase != nil and s.waves == 0, do: bot_wave(ctx, s), else: :ok
  end

  # His Moment of Opportunity is over: more Botherbots, and the shield of a step he was taken past during it.
  def on_timer(:moo_end, _data, ctx) do
    s = state(ctx)

    if s.phase != nil and s.moo do
      Encounter.chain(bot_wave(ctx, %{s | moo: false}), ctx, &next_shield/1)
    else
      :ok
    end
  end

  # The pillar that went off goes (only it: the next shield's may stand already).
  def on_timer(:pillar_gone, guids, _ctx) when is_list(guids), do: for(guid <- guids, do: {:despawn, guid})

  # The new Botherbots run once their circle is up.
  # They came at the walls: each sets off toward a random point of the room, so the bounces differ.
  def on_timer(:bots_go, _data, ctx) do
    s = state(ctx)
    new = for guid <- Context.spawned(ctx, "bots"), not Map.has_key?(s.bots, guid), do: guid
    Enum.reduce(new, {[], s}, fn guid, {actions, s} -> run(ctx, guid, inward(ctx, guid), actions, s) end)
  end

  # A Botherbot has reached the wall: the next run, mirrored, from where it stands.
  def on_timer({:bot, guid}, _data, ctx) do
    s = state(ctx)

    case s.bots do
      %{^guid => dir} when s.phase != nil -> run(ctx, guid, dir, [], s)
      _ -> :ok
    end
  end

  # The safety net: shielded, and no pillar of his has stood for `shield_safety_ms`: the shield breaks.
  def on_timer(:shield_watch, _data, ctx) do
    s = state(ctx)
    up_ms = Context.now(ctx) - Map.get(s, :shielded_at, Context.now(ctx))

    cond do
      s.phase == nil or not s.shield ->
        :ok

      generator_standing?(ctx) or up_ms < (args(ctx).extra["shield_safety_ms"] || @safety_ms) ->
        [{:timer, :shield_watch, watch_ms(ctx)}]

      true ->
        Logger.warning("[Script] #{args(ctx).name}: no generator stands (shield #{s.shields}, shielded #{up_ms} ms): the safety net breaks the shield", zone_id: ctx.world_id)
        break_shield(s, ctx, "no generator", 0, nil)
    end
  end

  def on_timer(name, data, ctx), do: super(name, data, ctx)

  @impl true
  def on_evade(ctx), do: Encounter.chain(super(ctx), ctx, &reset/1)

  @impl true
  def on_death(killer, ctx), do: Encounter.chain(super(killer, ctx), ctx, &reset/1)

  defp reset(ctx) do
    s = state(ctx)
    timers = for guid <- Map.keys(s.bots), do: {:cancel_timer, {:bot, guid}}

    {timers ++
       [
         {:cancel_timer, :first_bots},
         {:cancel_timer, :moo_end},
         {:cancel_timer, :pillar_gone},
         {:cancel_timer, :bots_go},
         {:cancel_timer, :shield_watch},
         {:set_flags, :self, %{invulnerable: false}},
         {:remove_aura, :self, @shield},
         {:despawn, {:spawned, "generators"}},
         {:despawn, {:spawned, "bots"}}
       ], Map.merge(s, fresh())}
  end

  # The shield breaks: his Moment of Opportunity, its end timed; the pillar that went off (`pillar`, a guid) goes
  # `pillar_ms` later. With no pillar named, every one of his goes.
  defp break_shield(s, ctx, cause, pillar_ms, pillar) do
    Logger.info("[Script] #{args(ctx).name}: the shield breaks (#{cause}, shield #{s.shields})", zone_id: ctx.world_id)
    mechanic(ctx, "shield", "broken")
    gone = if is_integer(pillar), do: [pillar], else: Context.spawned(ctx, "generators")

    pillar =
      if pillar_ms > 0,
        do: [{:timer, :pillar_gone, pillar_ms, gone}],
        else: for(guid <- gone, do: {:despawn, guid})

    # The pillar's explosion hurts the players: Explosion 77139, the spell the client's chain names for it (players
    # only, up to 20 in 200 m: its AoE target prerequisite). Retail footage, 2026-12-09: a level 10 player took
    # 1,143 + 380 and 822 + 675, about half their health. The safety net (no pillar) has no explosion.
    blast = if cause == "generator down", do: [{:cast, :self, @pillar_damage, :self}], else: []

    {[
       {:cancel_timer, :shield_watch},
       {:set_flags, :self, %{invulnerable: false}},
       {:remove_aura, :self, @shield}
     ] ++
       blast ++
       [
         {:cast, :self, @moo, :self},
         {:cancel_timer, :moo_end},
         {:timer, :moo_end, num_ms(args(ctx).extra["moo_ms"], @moo_ms)},
         {:signal, :map, "shield_broken", %{"boss" => "super_invulnotron"}}
       ] ++ pillar, %{s | shield: false, moo: true}}
  end

  # A living pillar of his (`spawned` keeps a unit's id until it despawns; a dead one does not count).
  defp generator_standing?(ctx) do
    Enum.any?(Context.spawned(ctx, "generators"), fn guid ->
      match?(%{alive?: true, creature_id: id} when id in @generators, Context.creature(ctx, guid))
    end)
  end

  defp watch_ms(ctx), do: args(ctx).extra["shield_watch_ms"] || @watch_ms

  # The shield of the lowest step his health has reached (phase 2: 75%, 3: 50%, 4: 25%), if he has not had it nor been
  # taken past it, and he is neither shielded nor in his Moment of Opportunity. The steps above it are skipped.
  defp next_shield(ctx) do
    s = state(ctx)
    step = if is_integer(s.phase), do: max(s.phase - 1, 0), else: 0

    if not s.shield and not s.moo and step > s.step, do: shield(ctx, s, step), else: :ok
  end

  # One shield, and a pillar for every step it stands for: the one reached and each skipped since the last shield
  # (a tester's reference video, 2026-12-10: taken from 75% to under 25% in one Moment of Opportunity, he had two
  # pillars to go to, the middle and a quadrant). Either breaks it.
  defp shield(ctx, s, step) do
    extra = args(ctx).extra
    {spots, used} = Enum.map_reduce((s.step + 1)..step//1, s.used, &pillar_spot(ctx, &2, &1))
    y = room_y(ctx)
    mechanic(ctx, "shield", "raised")
    where = Enum.map_join(spots, ", ", fn {quadrant, _} -> quadrant || "the middle" end)
    Logger.info("[Script] #{args(ctx).name}: shield #{s.shields + 1} (step #{step}), its pillars: #{where}", zone_id: ctx.world_id)

    generators =
      for {_quadrant, spot} <- spots,
          do: {:spawn, extra["generator"], at_floor(spot, y), [tag: "generators", count: 1, faction: extra["generator_faction"] || 1230] ++ level(ctx)}

    {[{:set_flags, :self, %{invulnerable: true}}, {:cast, :self, extra["shield_spell"] || @shield, :self}] ++
       generators ++
       [{:apply_aura, {:spawned, "generators"}, extra["beam_spell"] || @beam, :self}] ++
       [{:cancel_timer, :shield_watch}, {:timer, :shield_watch, watch_ms(ctx)}],
     s
     |> Map.merge(%{shield: true, shields: s.shields + 1, step: step, used: used})
     |> Map.put(:shielded_at, Context.now(ctx))}
  end

  # Where the pillar of step `step` stands: the middle for the last step, else a quadrant no pillar of his has stood
  # in, of those the data names (`[x, z]`, or `[x, y, z]` with its own floor height). `{{quadrant name or nil, spot},
  # used}`.
  defp pillar_spot(ctx, used, step) do
    pillars = args(ctx).extra["pillars"] || %{}
    quadrants = for name <- @quadrants, spot <- [spot(get_in(pillars, ["quadrants", name]))], spot != nil, do: {name, spot}
    last_step = max(length(args(ctx).phases) - 1, 1)
    free = Enum.reject(quadrants, &(elem(&1, 0) in used))

    case {step >= last_step, pillars["middle"], free, quadrants} do
      {true, [x, z], _, _} -> {{nil, {x / 1, z / 1}}, used}
      {_, _, [_ | _], _} -> pick(free, used)
      {_, _, [], [_ | _]} -> pick(quadrants, used)
      _ -> {{nil, Arena.center(room(ctx))}, used}
    end
  end

  defp spot([x, z]), do: {x / 1, z / 1}
  defp spot([x, y, z]), do: {x / 1, y / 1, z / 1}
  defp spot(_), do: nil

  defp at_floor({x, z}, y), do: {x, y, z}
  defp at_floor({_, _, _} = at, _y), do: at

  defp pick(choices, used) do
    {name, _} = choice = Enum.random(choices)
    {choice, used ++ [name]}
  end

  # The first Botherbots, once his health has reached `bots.first_below` percent.
  defp first_bots(ctx) do
    s = state(ctx)
    below = first_below(ctx)

    case Context.owner(ctx) do
      %{health_pct: pct, alive?: true} when below != nil and pct <= below and s.phase != nil and s.waves == 0 -> bot_wave(ctx, s)
      _ -> :ok
    end
  end

  defp first_below(ctx) do
    below = bots(ctx)["first_below"]
    if is_number(below), do: below
  end

  # A wave of Botherbots: the first with its warning and Phineas's line, the later ones with theirs.
  defp bot_wave(ctx, s) do
    bots = bots(ctx)
    texts = args(ctx).extra["texts"] || %{}
    lines = args(ctx).extra["lines"] || %{}
    room = room(ctx)
    y = room_y(ctx)
    first? = s.waves == 0

    count = if(first?, do: bots["first_count"] || 2, else: bots["count"] || 3)

    spawns =
      for _ <- 1..max(count, 1)//1 do
        {x, z} = Arena.wall_point(room, num(bots["edge_m"], 0.0))
        {:spawn, bot(ctx), {x, y, z}, [tag: "bots", count: 1, faction: bots["faction"] || 1322] ++ level(ctx)}
      end

    told = if(first?, do: panel(texts["first_bots"]) ++ say(lines["speaker"], lines["first_bots"]), else: panel(texts["more_bots"]))
    mechanic(ctx, "botherbots", if(first?, do: "first", else: "more"))
    {told ++ spawns ++ [{:cancel_timer, :bots_go}, {:timer, :bots_go, @smashy_ms}], %{s | waves: s.waves + 1}}
  end

  # A line in the client's urgent story panel (the warning frame of Icebox Mk. 2's "Beware!").
  defp panel(id) when is_integer(id), do: [{:packet, :players, ServerStoryPanelCustomShow.new(:urgent, id)}]
  defp panel(_id), do: []

  # A line of Phineas's (the client's text by its id, for the voice-over, and the words as an NPC say), as his scenes
  # say them. He says it where he is: in the Seminar, where his scene phineas2 left him.
  defp say(speaker, id) when is_integer(speaker) and is_integer(id) do
    case BezgelorData.get_text(id) do
      {:ok, text} ->
        words = text |> String.replace(~r/\$\(self\.visual=\d+\)/, "") |> String.trim()
        [{:say, {:creature_id, speaker}, {:line, id}}, {:say, {:creature_id, speaker}, words}]

      _ ->
        []
    end
  end

  defp say(_speaker, _id), do: []

  # A run of a Botherbot to the wall, and the timer for the next.
  defp run(ctx, guid, dir, actions, s) do
    case Context.creature(ctx, guid) do
      %{alive?: true, position: {x, _, z}} ->
        bots = bots(ctx)
        speed = num(bots["speed"], 10.0)
        {{tx, tz}, length, next} = Arena.leg(room(ctx), {x, z}, dir, num(bots["edge_m"], 0.0))
        ms = max(round(length / speed * 1000), @min_leg_ms)
        {actions ++ [{:move_to, guid, {tx, room_y(ctx), tz}, speed}, {:timer, {:bot, guid}, ms}], %{s | bots: Map.put(s.bots, guid, next)}}

      _ ->
        {actions, %{s | bots: Map.delete(s.bots, guid)}}
    end
  end

  # From where a new Botherbot stands toward a random point of the room.
  defp inward(ctx, guid) do
    case Context.creature(ctx, guid) do
      %{position: {x, _, z}} ->
        {tx, tz} = Arena.random_point(room(ctx), num(bots(ctx)["edge_m"], 0.0))
        if Arena.dist({x, z}, {tx, tz}) > 0.1, do: {tx - x, tz - z}, else: Arena.random_direction()

      _ ->
        Arena.random_direction()
    end
  end

  defp bots(ctx), do: args(ctx).extra["bots"] || %{}

  # The room (`extra.room`): a circle (`center` [x, z], `radius_m`) or the corners of its walls (`points`).
  defp room(ctx) do
    case args(ctx).extra["room"] do
      %{"points" => [_, _, _ | _] = points} -> %{points: for([x, z] <- points, do: {x / 1, z / 1})}
      %{"center" => [x, z], "radius_m" => r} -> %{center: {x / 1, z / 1}, radius: r / 1}
      _ -> owner_room(ctx)
    end
  end

  # (no room in the data: a circle of 30 m about him)
  defp owner_room(ctx) do
    {x, _, z} = (Context.owner(ctx) || %{position: {0.0, 0.0, 0.0}}).position
    %{center: {x, z}, radius: 30.0}
  end

  # The height of the room's floor (`extra.room.y`), else his.
  defp room_y(ctx) do
    case args(ctx).extra["room"] do
      %{"y" => y} when is_number(y) -> y / 1
      _ -> elem((Context.owner(ctx) || %{position: {0.0, 0.0, 0.0}}).position, 1)
    end
  end

  defp bot(ctx) do
    case bots(ctx)["creature"] do
      %{"normal" => n, "veteran" => v} -> if(Encounter.difficulty(ctx) == "veteran", do: v, else: n)
      id when is_integer(id) -> id
      _ -> if(Encounter.difficulty(ctx) == "veteran", do: 71_213, else: 68_101)
    end
  end

  defp level(ctx) do
    case (Context.owner(ctx) || %{})[:level] do
      level when is_integer(level) -> [level: level]
      _ -> []
    end
  end

  defp num(n, _default) when is_number(n), do: n / 1
  defp num(_, default), do: default

  defp num_ms(n, _default) when is_number(n), do: round(n)
  defp num_ms(_, default), do: default

  defp mechanic(ctx, mechanic, outcome),
    do: Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: args(ctx).name, mechanic: mechanic, outcome: outcome})
end

defmodule BezgelorWorld.Scripts.ProtogamesAcademy.Generator do
  @moduledoc """
  An Energized Generator (68062), Super-Invulnotron's pillar (`Scripts.ProtogamesAcademy.SuperInvulnotron`). Players
  do not destroy it (a tester's review of reference videos, 2026-12-08): it takes no damage, no spell takes it as a
  target and it never fights.

  It holds its Electrical Field (78985, an endless 8 m circle) on from the moment it appears, executed every
  `@field_ms` (`repeat_ms`). The field's Proxy row sets off Pillar Explosion (76981) only on Super-Invulnotron (target
  prerequisite 36882, `Spell.Prerequisite`): it removes his Super ProtoShield aura and despawns the pillar 200 ms on
  (its DespawnUnit row; here his script's `pillar_gone`). Its visual is the explosion, once: the pillar is gone before
  the field's next tick (a tester, 2026-12-10: three explosions while it stood 1.5 s). The shield here is also a
  script flag, so the explosion tells him: the shield is broken.

  A pillar that goes off on him while he is not shielded (one left standing when another broke his shield) explodes,
  goes as any does (76981's own DespawnUnit row, `Spell.UnitEffects`), and does nothing else: his script breaks no
  shield he does not have (a tester, 2026-12-10; no footage shows it).
  """
  use BezgelorWorld.Script, creature: 68_062

  @boss [68_096, 71_209]
  @field 78_985
  @pillar_explosion 76_981
  # (how often the held field looks who stands in it: designed, `docs/design/designed-values.md`)
  @field_ms 500

  @impl true
  def on_load(_ctx) do
    [
      {:set_flags, :self, %{invulnerable: true, untargetable: true, passive: true, stationary: true}},
      {:auto_attack, :self, false},
      {:cast, :self, @field, :self, repeat_ms: @field_ms}
    ]
  end

  # It went off on him: he is told (his script breaks his shield if he has one, and does nothing if not).
  @impl true
  def on_spell_hit(@pillar_explosion, _hit, ctx), do: for(id <- @boss, do: {:signal, {:creature_id, id}, :generator_down, ctx.owner})

  def on_spell_hit(_spell4_id, _hit, _ctx), do: :ok
end

defmodule BezgelorWorld.Scripts.ProtogamesAcademy.Botherbot do
  @moduledoc """
  A Botherbot (68101; veteran 71213), brought by Super-Invulnotron's shields. It attacks nobody: it holds Smashy
  (77081) on and runs about the room, steered by his script (`Scripts.ProtogamesAcademy.SuperInvulnotron`), a hazard to
  step around (a tester's review of reference videos, 2026-12-08).

  Smashy, from its client rows: a 2 s cast whose 6 m circle (TelegraphDamage 14244) fills over the cast (ramp-in
  2 s), then an endless spell (duration 0xFFFFFFFF) whose 6 m circle (14243, no end time) stays about the bot (it is
  placed on the caster, targetTypeFlags 1, so the client keeps it on the bot as it moves) and whose Damage row
  (tech 0.15) ticks every 250 ms on whoever is in it. Its "[DNT] Forced Move" (77084) has one row only, a Proxy of
  Smashy onto the bot itself: the bot's run is not in the spells. The veteran row (prerequisite 14893) adds
  Bothersome Blade (81965, physical 1.5) every 2 s. Here the bot casts Smashy once as it appears and holds it on,
  its damage every 2 s where the bot then is (`repeat_ms`), both circles at once (`every_area`). A repeat that strikes nobody sends the client no Go
  (`quiet_repeats`): each Go started the spell's visuals on the bot again, four times a second, and its arms did not
  spin as it ran (a tester, 2026-12-10; guess: that the Gos were the cause).

  On normal it takes no damage and no spell takes it as a target, so it never stops to fight (guess: that normal's
  Botherbots cannot be destroyed; veteran's challenge 4935 wants five destroyed, so veteran's can be).
  """
  use BezgelorWorld.Script, creature: [68_101, 71_213]

  alias BezgelorWorld.Script.Context

  @smashy 77_081
  # The client's row ticks every 250 ms; retail footage shows a double hit (both 6 m circles) about every 2 s
  # (a tester, 2026-12-10: 250 ms hit far too often), so each execution takes both circles (`every_area`).
  @tick_ms 2_000

  @impl true
  def on_load(ctx) do
    normal? = ((Context.instance(ctx) || %{})[:difficulty] || 0) == 0
    flags = if normal?, do: %{passive: true, invulnerable: true, untargetable: true}, else: %{passive: true}
    [{:set_flags, :self, flags}, {:auto_attack, :self, false}, {:cast, :self, @smashy, :self, repeat_ms: @tick_ms, quiet_repeats: true, every_area: true}]
  end
end

defmodule BezgelorWorld.Scripts.WarOfTheWilds do
  @moduledoc """
  War of the Wilds (world 1393, an adventure, level 25 and veteran 50): a tug of war between the Skeech and the Moodies. Runs once per instance. Research and
  the label of every value: `docs/research/2026-10-13-war-of-the-wilds.md`, `docs/dungeons/war-of-the-wilds.md`; the data is the `adventure` block of
  `war-of-the-wilds.json` (`tools/research/wotw.py`).

  ## The run

    1. The first player decides the side: an Exile group fights Dominion champions (the intro "The Short Straw" is event 170, the strategy objectives 175), a
       Dominion group Exile champions (171, 176). The script starts the adventure's event 158 (the medals, the three bars) and the intro, a chain of ten steps
       (`.Event`, on `Scripts.AdventureChain`): meet the professor, kill the rootbrutes, build the first totem, follow the professor out of the cave, retake a control
       point, kill the enemy warrior, the briefing. What the war is about (the Giant Moodie Totem, the Chieftain, the shrine bosses) cannot be hurt before it begins.
    2. **The war.** 13 control points (Energy Nodes) lie along the way from the Skeech base to the Moodie lair; the first is the one the intro retook. A player takes
       a control point by activating it (a Moodie Guardian and two minions stand at most of them: they must be dead first). Every control point held spawns Skeech
       soldiers; every one the Moodies hold spawns Moodies; the two armies march to the front and fight (`.Army`: the creature AI does not fight creatures, so it is
       scripted). Five AI **champions** (the Moodies' team: a Warrior, a Medic and three more of ten classes) roam as a group, capture back what they can, heal each other,
       ask for assistance and come back 60 s after they fall. Three neutral **shrine bosses** (the spider in the north, the giant in the middle, the crystal guardian in
       the south) guard the Ancient Shrines; killing one lets the group take its shrine, which gives the Skeech a line of upgrades (Battle, Magic, Hunt).
    3. The **army level** (0 to 10, the client's HUD) grows with captures, holding control points, shrines and champion kills (`.Control`); the Moodie Chieftain atop
       the Giant Totem hits less hard with every level. The Skeech soldiers are promoted at the three huts (a tier-2 unit for 5 promotion points, a tier-3 unit for 10 once the
       line's shrine is taken).
    4. **Strategy objectives** (events 175 / 176): when the group has captured 10 and 15 control points (5 and 10 on veteran) or ten minutes have passed, one of seven
       timed objectives appears, never twice (`.Strategy`). Two of them make gold.
       The first time the group holds 3, 7 and 11 control points, a veteran group gets gear (`BezgelorData.AdventureLoot.held/1`).
    5. The group wins when the Giant Moodie Totem falls (bar 1659 / objective 408) and loses when the Giant Skeech Totem does (1658). Medals: bronze for completing, silver
       for 5 champion kills more than the team's deaths, all 13 control points and one optional, gold two.

  GM signals (`/c script signal <name>`): `skip_intro`, `capture_<n>`, `moodie_<n>` (give control point n to a side), `level_<n>`, `points_<n>`, `strategy`, `strategy_<key>`,
  `kills_<n>`, `deaths_<n>`, `shrine_<key>` (kill that shrine's boss, then take its shrine), `muster` (every source of soldiers is due), `squad_at` (a Moodie soldier at a position), `win`, `lose`.

  Test knobs (`Application` env of `:bezgelor_world`): `:wotw_side` ("exile" or "dominion") fixes the side, `:wotw_team` (a list of champion class keys) the champions.

  Logging `[Dungeon] War of the Wilds`; events `encounter.mechanic` (`start`, `war`, `captured`, `recaptured`, `level`, `shrine`, `champion down`, `strategy`, `promoted`,
  `assist`, `won`, `lost`), `instance.completed`. The HUD gets the client's own LuaEvents (`NWADV_*`, LuaEvent.tbl 64-72 and 87).
  """
  use BezgelorWorld.Script, map: 1393

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter, HeldHazards, PlaceHealth}
  alias BezgelorWorld.Scripts.AdventureChain
  alias BezgelorWorld.Scripts.WarOfTheWilds.{Army, Control, Strategy}
  alias BezgelorData.{AdventureLoot, Instances}

  @world 1393
  @tick_ms 2_000
  @lines ~w(battle magic hunt)
  # The Moodies' faction, hostile to the players of both sides.
  @moodies 891

  # What the people of the intro say when a step begins, and every minute until it is done (our words: the client's tables have no text for them). The first
  # professor stands in the cave, the second outside it.
  @intro_lines %{
    "meet" => {:cave, "I am here, deeper in the cave! Come and talk to me."},
    "rootbrutes" => {:cave, "Rootbrutes stand on that energy source. Clear them away!"},
    "build" => {:cave, "Now use the Energy Node and build a Skeech totem on it."},
    "follow" =>
      {:cave, "Well done! Now leave the cave. I will be outside, at the mark on your map."},
    "observe" => {:outside, "Here I am. Talk to me, and look at those Skeech!"},
    "moodies" => {:outside, "Moodies hold the control point down there. Defeat them!"},
    "retake" => {:outside, "Now use the Moodie Totem and take the control point back."},
    "warrior" =>
      {:outside, "An enemy warrior stands at the control point! Defeat them before you go on."},
    "commander" => {:commander, "Over here, near the cave! Talk to me."}
  }

  # What the commander says in the 41 s briefing (our words), in milliseconds from its start. The Moodies march on the first control point as soon as the war begins.
  @briefing [
    {2_000,
     "Skeech soldiers come from every control point we hold, Moodies from every one they hold. Take their totems and use the Energy Nodes."},
    {15_000,
     "We win when the Giant Moodie Totem falls, and lose when the Giant Skeech Totem does."},
    {29_000, "The Moodies will march on the control point you have just taken. Hold it!"}
  ]

  @doc "The adventure's data (`adventure` of the instance document)."
  def adventure, do: (Instances.for_world(@world) || %{})["adventure"] || %{}

  # -- pure helpers of the data -------------------------------------------------------------------------------------------------------------

  @doc "The side of a group by the first player's faction (166 Dominion, 167 Exile)."
  def side_for(faction) when faction == 166, do: "dominion"
  def side_for(_faction), do: "exile"

  @doc """
  The champions of a run: the Warrior, the Medic, a second healer and two more at random from the rest of the roster (never the same twice).
  `rand` picks and shuffles (tests fix them).
  """
  def pick_team(roster, size \\ 5, shuffle \\ &Enum.shuffle/1) do
    by_key = Map.new(roster, &{&1["key"], &1})
    always = [by_key["warrior"], by_key["medic"]]
    healer = by_key |> Map.take(["esper_cc", "slinger_heal"]) |> Map.values() |> shuffle.() |> hd()
    rest = roster |> Enum.reject(&(&1 in always or &1 == healer)) |> shuffle.() |> Enum.take(size - 3)
    always ++ [healer | rest]
  end

  # -- load ----------------------------------------------------------------------------------------------------------------------------------------

  @impl true
  def on_load(ctx) do
    instance = Context.instance(ctx)

    state = %{
      difficulty: (instance && instance[:difficulty]) || 0,
      started_at: now(ctx),
      war_at: nil,
      side: nil,
      phase: :wait,
      nodes: %{},
      node_guid: %{},
      units: %{},
      pending: %{},
      st: %{},
      spawn_at: %{},
      recapture: %{},
      guard_gone: %{},
      champions: %{},
      goal: nil,
      shrines: %{},
      upgrades: %{"skeech" => zero_lines(), "moodie" => zero_lines()},
      points: 0.0,
      level: 0,
      progress: 0,
      reported: %{},
      kills: 0,
      deaths: 0,
      promo: 0,
      captures: 0,
      neutral_captures: 0,
      rewarded: [],
      strategy: %{done: 0, used: [], running: false, current: nil, since: 0, objective: nil, event: nil, target: nil},
      optionals: 0,
      assist: nil,
      assist_cd: %{},
      intro_cave: nil,
      hp: %{skeech: 100, moodie: 100},
      last_tick: now(ctx),
      heal_at: now(ctx) - 60_000,
      moodie_kills: 0,
      complete: false
    }

    Logger.info("[Dungeon] War of the Wilds started (difficulty #{state.difficulty}, #{inspect(instance && instance.owner)})", zone_id: @world)
    {[], state}
  end

  defp zero_lines, do: Map.new(@lines, &{&1, 0})

  # The first player decides the side; the others get the HUD.
  @impl true
  def on_add_to_map(%{type: :player} = player, ctx) do
    s = state(ctx)

    cond do
      s.side == nil ->
        side = Application.get_env(:bezgelor_world, :wotw_side) || side_for(player.faction)
        start_adventure(side, s, ctx)

      s.complete ->
        :ok

      s.phase == :war ->
        {(hud(%{s | reported: %{}}, ctx, [player.guid]) |> elem(0)) ++ enemies_now(player, s, ctx),
         s}

      true ->
        {enemies_now(player, s, ctx), s}
    end
  end

  def on_add_to_map(%{type: :creature} = unit, ctx) do
    s = state(ctx)

    cond do
      s.side == nil -> :ok
      s.phase == :intro and unit.creature_id in war_targets(ctx) -> {spare(unit.guid), s}
      true -> register(unit, s, ctx)
    end
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  defp adv_side(s), do: adventure()["sides"][s.side]
  defp veteran?(ctx), do: Encounter.difficulty(ctx) == "veteran"
  defp diff(ctx), do: if(veteran?(ctx), do: "veteran", else: "normal")
  defp level(ctx), do: if(veteran?(ctx), do: 50, else: 25)
  defp pos([x, y, z]), do: {x / 1, y / 1, z / 1}
  defp places, do: adventure()["places"]
  defp army_cfg, do: adventure()["army"]
  defp control_cfg, do: adventure()["control"]
  defp creatures_cfg, do: adventure()["creatures"]
  defp champion_cfg, do: adventure()["champions"]

  # The creature row of an army unit at a difficulty: the veteran row where there is one.
  defp unit_cid(u, ctx), do: if(veteran?(ctx) and u["vet_creature"], do: u["vet_creature"], else: u["creature"])

  defp unit_hp(key, s, ctx) do
    u = adventure()["units"][key]
    base = u["health"][diff(ctx)]
    if u["side"] == "skeech", do: round(base * (1 + army_cfg()["level_bonus"] * s.level)), else: PlaceHealth.of(ctx, base)
  end

  # -- the start --------------------------------------------------------------------------------------------------------------------------------------

  defp start_adventure(side, s, ctx) do
    adv = adventure()
    s = %{s | side: side, phase: :intro}
    sp = adv["sides"][side]
    Logger.info("[Dungeon] War of the Wilds: #{side} group, intro event #{sp["intro_event"]}", zone_id: @world)
    mechanic("start", "#{side} group")

    actions = [
      {:public_event, :start, adv["main_event"]},
      # (the two health bars and the optional request are not initial objectives in the table: the script switches them on)
      {:public_event, :activate, adv["main_event"], adv["objectives"]["skeech_health"]},
      {:public_event, :activate, adv["main_event"], adv["objectives"]["moodie_health"]},
      {:public_event, :activate, adv["main_event"], adv["request_objective"]},
      {:public_event, :set, adv["main_event"], {adv["objectives"]["skeech_health"], 100}},
      {:public_event, :set, adv["main_event"], {adv["objectives"]["moodie_health"], 100}},
      {:public_event, :start, sp["intro_event"]},
      {:signal, {:public_event, sp["intro_event"]}, :begin, %{variant: 0}},
      {:timer, :tick, @tick_ms},
      {:timer, {:intro_line, "meet"}, 10_000}
    ]

    early =
      for id <- war_targets(ctx), c <- Context.creatures(ctx, id), a <- spare(c.guid), do: a

    {actions ++ early, s}
  end

  # What the war is about stands in the zone from the start: the Giant Moodie Totem with its Chieftain, and the three shrine bosses. The script counts their deaths
  # only once the war has begun. So they cannot be hurt and do not fight before that (ours; `static_setup/2` lifts it).
  defp war_targets(ctx) do
    c = creatures_cfg()

    [c["giant_moodie"], c["chieftain"]] ++
      for({_key, sh} <- places()["shrines"], id <- shrine_boss_ids(sh, ctx), do: id)
  end

  defp spare(guid), do: [{:set_flags, guid, %{passive: true, invulnerable: true}}]

  # The intro ended (the briefing is over, or the GM skipped it): the war begins.
  defp begin_war(%{phase: :war} = s, _ctx), do: {[], s}

  defp begin_war(s, ctx) do
    adv = adventure()
    pl = places()
    t = now(ctx)
    Logger.info("[Dungeon] War of the Wilds: the war begins", zone_id: @world)
    mechanic("war", "13 control points")

    # the nodes (the first is the one the intro retook) and their guards
    {node_actions, s} =
      Enum.reduce(pl["totems"], {[], %{s | phase: :war, war_at: t, nodes: %{}}}, fn tot, {acts, s} ->
        owner = if tot["index"] == 1, do: :skeech, else: String.to_atom(tot["initial"])
        {a, s} = put_node(s, tot["index"], owner, ctx)
        {g, s} = if tot["guarded"] and owner != :skeech, do: spawn_guards(s, tot["index"], :moodie, ctx), else: {[], s}
        {acts ++ a ++ g, s}
      end)

    {st, setup, s} = static_setup(s, ctx)
    s = %{s | st: st}
    # the commander stays after the intro (the intro's own one goes with its event): he announces the strategy objectives
    cmd = adv_side(s)["commander"]
    s = push_pending(s, cmd, %{kind: :commander})
    commander = [{:spawn, cmd, pos(pl["skeech_base"]["commander"]), %{tag: :commander, faction: 219, level: level(ctx)}}]
    {champs, s} = spawn_champions(s, ctx)
    spawn_at = Map.new([:base, :lair | Map.keys(s.nodes)], fn k -> {k, t + 8_000} end)
    s = %{s | spawn_at: spawn_at, strategy: %{s.strategy | since: t}, promo: control_cfg()["promotion"]["start"]}
    {hud_actions, s} = hud(%{s | reported: %{}}, ctx, :players)
    bars = [{:public_event, :set, adv["main_event"], {adv["objectives"]["destroy"], 0}}]

    {node_actions ++ setup ++ commander ++ champs ++ bars ++ hud_actions, s}
  end

  # The things the instance data already put in the zone (phase 0): the Giant Totems, the Queen, the Chieftain, the huts, the three shrine bosses. Each is found; one that
  # is missing (a zone started without its static spawns) is spawned by the script from the same data.
  defp static_setup(s, ctx) do
    c = creatures_cfg()
    pl = places()
    sk = pl["skeech_base"]
    mo = pl["moodie_base"]

    items =
      [
        {:giant_moodie, [c["giant_moodie"]], pos(mo["totem"]), 891,
         %{stationary: true, passive: false, invulnerable: false}},
        {:chieftain, [c["chieftain"]], pos(mo["chieftain"]), 891,
         %{stationary: true, passive: false, invulnerable: false}},
        {:giant_skeech, [c["giant_skeech"]], pos(sk["totem"]), 890,
         %{stationary: true, passive: true}},
        {:queen, [c["queen"]], pos(sk["queen"]), 219, %{passive: true, stationary: true}}
      ] ++
        for(
          {line, cid} <- c["huts"],
          do:
            {{:hut, line}, [cid], pos(sk["huts"][line]), 219,
             %{passive: true, stationary: true, invulnerable: true}}
        ) ++
        for(
          {key, sh} <- pl["shrines"],
          do:
            {{:boss, key}, shrine_boss_ids(sh, ctx), pos(sh["position"]), 897,
             %{passive: false, invulnerable: false}}
        )

    Enum.reduce(items, {%{huts: %{}, shrines: %{}}, [], s}, fn {name, ids, position, faction, flags}, {st, acts, s} ->
      found = Enum.find_value(ids, fn id -> ctx |> Context.creatures(id) |> List.first() end)

      if found do
        {put_static(st, name, found.guid), acts ++ [{:set_flags, found.guid, flags}] ++ static_extra(name, found.guid, s, ctx), s}
      else
        cid = List.last(ids)
        s = push_pending(s, cid, %{kind: :static, name: name, flags: flags})
        {st, acts ++ [{:spawn, cid, position, %{tag: :statics, faction: faction, level: level(ctx)}}], s}
      end
    end)
    |> then(fn {st, acts, s} -> {fill_shrines(st, pl), acts, s} end)
  end

  # What a static creature needs besides its flags: the Chieftain's damage at the army's level.
  defp static_extra(:chieftain, guid, s, ctx), do: [{:set_damage_scale, guid, dark_scale(s, ctx)}]
  defp static_extra(_name, _guid, _s, _ctx), do: []

  defp put_static(st, {:hut, line}, guid), do: put_in(st.huts[guid], line)
  defp put_static(st, {:boss, key}, guid), do: put_in(st.shrines[key], guid)
  defp put_static(st, name, guid), do: Map.put(st, name, guid)

  # The shrines' state from the bosses found (a boss registered later fills its own).
  defp fill_shrines(st, pl) do
    shrines =
      for {key, sh} <- pl["shrines"], into: %{} do
        {key, %{state: :guarded, boss: st.shrines[key], shrine: nil, line: sh["line"], since: nil}}
      end

    %{st | shrines: shrines}
  end

  # The boss's creature rows to look for: the veteran row first at the veteran difficulty.
  defp shrine_boss_ids(sh, ctx) do
    cid = sh["boss"]
    vet = Enum.find_value(adventure_encounters(), fn e -> e["creature_id"]["normal"] == cid && e["creature_id"]["veteran"] end)
    if veteran?(ctx) and vet, do: [vet, cid], else: [cid]
  end

  defp adventure_encounters, do: (Instances.for_world(@world) || %{})["encounters"] || []

  # -- registering what appears ------------------------------------------------------------------------------------------------------------------

  defp push_pending(s, cid, spec), do: %{s | pending: Map.update(s.pending, cid, [spec], &(&1 ++ [spec]))}

  defp pop_pending(s, cid) do
    case Map.get(s.pending, cid) do
      [spec | rest] -> {spec, %{s | pending: if(rest == [], do: Map.delete(s.pending, cid), else: Map.put(s.pending, cid, rest))}}
      _ -> {nil, s}
    end
  end

  # A creature the script spawned has arrived: it is told what it is.
  defp register(%{guid: guid, creature_id: cid, position: p}, s, ctx) do
    case pop_pending(s, cid) do
      {nil, _} -> intro_npc(guid, cid, s, ctx)
      {spec, s} -> registered(spec, guid, p, s, ctx)
    end
  end

  # Professor Darven (and Director Gigasta) stands twice in the intro, in the cave and outside: the one in the cave is told to go when the group has followed.
  defp intro_npc(guid, cid, s, ctx) do
    sp = adv_side(s)

    cond do
      cid == sp["professor"] and s.intro_cave == nil ->
        {[], %{s | intro_cave: guid}}

      cid == sp["warrior"] and mixed?(s, Context.players(ctx)) ->
        {[{:set_faction, guid, enemy_faction(s, ctx)}], s}

      true ->
        :ok
    end
  end

  # The champions are of the other side than the first player's: friends of a member of that side, who could not hurt them. For a group of both sides they are of
  # the Moodies' faction, which is hostile to both.
  defp enemy_faction(s, ctx),
    do:
      if(mixed?(s, Context.players(ctx)),
        do: @moodies,
        else: adv_side(s)["champion_faction"]
      )

  # Is anybody here not of the run's side? (The first player decides that side, and may have left since.)
  defp mixed?(s, players), do: Enum.any?(players, &(side_for(&1.faction) != s.side))

  # A player of the other side who comes later: the champions that live and the intro's warrior are of that faction from now on.
  defp enemies_now(player, s, ctx) do
    champions =
      for {_key, %{guid: guid}} when is_integer(guid) <- s.champions,
          match?(%{alive?: true}, Context.creature(ctx, guid)),
          do: guid

    warriors = for c <- Context.creatures(ctx, adv_side(s)["warrior"]), do: c.guid

    if mixed?(s, [player]),
      do: for(guid <- champions ++ warriors, do: {:set_faction, guid, @moodies}),
      else: []
  end

  defp registered(%{kind: :node, idx: idx}, guid, _p, s, _ctx) do
    n = %{s.nodes[idx] | guid: guid}
    {[{:set_flags, guid, %{passive: true, stationary: true, invulnerable: true}}], %{s | nodes: Map.put(s.nodes, idx, n), node_guid: Map.put(s.node_guid, guid, idx)}}
  end

  defp registered(%{kind: :unit} = spec, guid, p, s, ctx) do
    key = spec.key
    u = adventure()["units"][key]
    hp = unit_hp(key, s, ctx)

    rec = %{side: spec.side, key: key, tier: u["tier"], line: u["line"], kind: spec[:role] || :unit, node: spec[:node], born: now(ctx), ordered_at: now(ctx), target: nil, pos0: p}

    base = [{:set_max_health, guid, hp}]

    flags =
      cond do
        rec.kind == :guard -> [{:set_flags, guid, %{stationary: true, passive: spec.side == :skeech}}]
        spec.side == :skeech -> [{:set_flags, guid, %{passive: true}}]
        true -> []
      end

    aura =
      cond do
        u["aura"] -> [{:apply_aura, guid, u["aura"]}]
        u["disguise"] && u["tier"] == 3 -> [{:apply_aura, guid, u["disguise"]}]
        true -> []
      end

    {base ++ flags ++ aura, %{s | units: Map.put(s.units, guid, rec)}}
  end

  defp registered(%{kind: :champion, key: key}, guid, _p, s, _ctx) do
    ch = Map.put(s.champions[key] || %{}, :guid, guid)

    rec = %{side: :moodie, key: key, tier: 3, line: nil, kind: :champion, node: nil, born: 0, ordered_at: 0, target: nil, pos0: nil}
    {[], %{s | champions: Map.put(s.champions, key, ch), units: Map.put(s.units, guid, rec)}}
  end

  defp registered(%{kind: :shrine, key: key}, guid, _p, s, _ctx) do
    sh = %{s.st.shrines[key] | shrine: guid}
    {[{:set_flags, guid, %{passive: true, stationary: true, invulnerable: true}}], put_in(s.st[:shrines], Map.put(s.st.shrines, key, sh))}
  end

  defp registered(%{kind: :static, name: name, flags: flags}, guid, _p, s, ctx) do
    s =
      case name do
        {:hut, line} -> put_in(s.st.huts[guid], line)
        {:boss, key} -> update_in(s.st.shrines[key], &Map.put(&1, :boss, guid))
        other -> %{s | st: Map.put(s.st, other, guid)}
      end

    {[{:set_flags, guid, flags}] ++ static_extra(name, guid, s, ctx), s}
  end

  defp registered(%{kind: :commander}, guid, _p, s, _ctx),
    do: {[{:set_flags, guid, %{passive: true, stationary: true, invulnerable: true}}], s}

  defp registered(%{kind: :pad}, guid, _p, s, _ctx),
    do: {[{:set_flags, guid, %{passive: true, stationary: true, invulnerable: true}}], %{s | assist: s.assist && Map.put(s.assist, :pad, guid)}}

  defp registered(%{kind: :pad_ai}, guid, _p, s, _ctx), do: {[{:set_flags, guid, %{passive: true, stationary: true, invulnerable: true}}], s}

  defp registered(_spec, _guid, _p, _s, _ctx), do: :ok

  # -- the control points ---------------------------------------------------------------------------------------------------------------------------

  defp node_cid(:neutral, ctx), do: if(veteran?(ctx), do: creatures_cfg()["node_vet"], else: creatures_cfg()["node"])
  defp node_cid(:skeech, _ctx), do: creatures_cfg()["skeech_totem"]
  defp node_cid(:moodie, _ctx), do: creatures_cfg()["moodie_totem"]

  defp node_data(idx), do: Enum.find(places()["totems"], &(&1["index"] == idx))

  # Put the creature of a control point (and note its owner); the old one, if any, goes.
  defp put_node(s, idx, owner, ctx) do
    tot = node_data(idx)
    old = s.nodes[idx]
    removal = if old && old.guid, do: [{:despawn, old.guid}], else: []
    s = if old && old.guid, do: %{s | node_guid: Map.delete(s.node_guid, old.guid)}, else: s
    n = %{owner: owner, guid: nil, pos: pos(tot["position"])}
    cid = node_cid(owner, ctx)
    s = push_pending(%{s | nodes: Map.put(s.nodes, idx, n)}, cid, %{kind: :node, idx: idx})
    {removal ++ [{:spawn, cid, n.pos, %{tag: :nodes, faction: 219, level: level(ctx)}}], s}
  end

  # The guards of a control point: a Guardian and two minions of the holder (the Moodies' ones are what the group clears).
  defp spawn_guards(s, idx, side, ctx) do
    g = army_cfg()["guard"]
    key_g = "#{side}_guardian"
    key_m = "#{side}_basic"
    center = s.nodes[idx].pos
    offsets = Enum.take(places_offsets(), 1 + g["minions"])

    keys = [key_g | List.duplicate(key_m, g["minions"])]

    Enum.zip(keys, offsets)
    |> Enum.reduce({[], s}, fn {key, {dx, dz}}, {acts, s} ->
      {x, y, z} = center
      {a, s} = spawn_unit(s, key, {x + dx, y, z + dz}, %{role: :guard, node: idx}, ctx)
      {acts ++ a, s}
    end)
  end

  defp places_offsets, do: [{5.0, 3.0}, {-4.0, 4.5}, {3.0, -5.0}]

  # A unit of the army arrives (the registration tells it who it is).
  defp spawn_unit(s, key, position, extra, ctx) do
    u = adventure()["units"][key]
    side = String.to_atom(u["side"])
    cid = unit_cid(u, ctx)
    faction = if side == :skeech, do: 890, else: 891
    s = push_pending(s, cid, Map.merge(%{kind: :unit, key: key, side: side}, extra))
    {[{:spawn, cid, position, %{tag: :army, faction: faction, level: level(ctx)}}], s}
  end

  defp guards_alive(s, idx), do: Enum.count(s.units, fn {_g, u} -> u.kind == :guard and u.node == idx and u.side == :moodie end)

  # A player activates something.
  @impl true
  def on_activate(player, unit, _kind, ctx) do
    s = state(ctx)

    cond do
      s.side == nil -> :ok
      s.phase != :war -> :ok
      Map.has_key?(s.node_guid, unit.guid) -> capture(player, s.node_guid[unit.guid], s, ctx)
      Map.has_key?(s.st.huts, unit.guid) -> hut(player, s.st.huts[unit.guid], s, ctx)
      true -> shrine_activate(player, unit.guid, s, ctx)
    end
  end

  defp capture(player, idx, s, ctx) do
    n = s.nodes[idx]

    cond do
      n.owner == :skeech ->
        :ok

      guards_alive(s, idx) > 0 ->
        Logger.warning("[Dungeon] War of the Wilds: #{player.name} cannot take control point #{idx}: #{guards_alive(s, idx)} guards are alive", zone_id: @world)
        {[{:say, n.guid, "The guards are still standing."}], s}

      true ->
        took(s, idx, ctx, player.name)
    end
  end

  # The control point goes to the Skeech.
  defp took(s, idx, ctx, who) do
    n = s.nodes[idx]
    was = n.owner
    {acts, s} = put_node(s, idx, :skeech, ctx)
    {guard, s} = spawn_guards_skeech(s, idx, ctx)
    s = %{s | captures: s.captures + 1, neutral_captures: s.neutral_captures + if(was == :neutral, do: 1, else: 0), recapture: Map.delete(s.recapture, idx), guard_gone: Map.delete(s.guard_gone, idx)}
    s = add_points(s, Control.points(control_cfg(), :capture)) |> then(&%{&1 | promo: &1.promo + Control.promotion(control_cfg(), :capture)})
    Logger.info("[Dungeon] War of the Wilds: #{who} took control point #{idx} (#{s.captures} captures, #{Control.held(owners(s), :skeech)} held)", zone_id: @world)
    mechanic("captured", "control point #{idx}")
    {more, s} = after_change(s, ctx)
    {gear, s} = reward_points(s)
    {acts ++ guard ++ more ++ gear, s}
  end

  # The gear for holding so many control points, each number once in a run: one lost and retaken pays nothing more.
  defp reward_points(s) do
    held = Control.held(owners(s), :skeech)
    due = for n <- AdventureLoot.held(@world), held >= n, n not in s.rewarded, do: n
    {for(n <- due, do: {:adventure_gear, :players, "#{n} control points"}), %{s | rewarded: due ++ s.rewarded}}
  end

  defp spawn_guards_skeech(s, idx, ctx) do
    {x, y, z} = s.nodes[idx].pos
    spawn_unit(s, "skeech_guardian", {x + 4.0, y, z + 3.0}, %{role: :guard, node: idx}, ctx)
  end

  defp owners(s), do: Map.new(s.nodes, fn {i, n} -> {i, n.owner} end)

  # The totems changed hands: the counts, the level, the strategy clock.
  defp after_change(s, ctx) do
    {hud_acts, s} = hud(s, ctx, :players)
    {strat, s} = maybe_strategy(s, ctx)
    {hud_acts ++ strat, s}
  end

  # -- the huts: promotions ----------------------------------------------------------------------------------------------------------------

  defp hut(player, line, s, ctx), do: promote(s, player.guid, nil, line, nil, ctx)

  @tier3_keys %{
    "battle" => {"skeech_tribeguard", "skeech_berserker"},
    "magic" => {"skeech_frost_shaman", "skeech_blood_shaman"},
    "hunt" => {"skeech_packmaster", "skeech_skug_herder"}
  }
  @tier2_keys %{"battle" => "skeech_warrior", "magic" => "skeech_shaman", "hunt" => "skeech_hunter"}

  # Promote a Skeech unit near the caster: a basic one to the line's tier 2 (5 points); a tier-2 one of the line to tier 3 (10 points, the line's shrine taken).
  defp promote(s, caster, target, line, tier, ctx) do
    cc = control_cfg()["promotion"]
    view = Context.player(ctx, caster)
    here = view && view.position

    candidates =
      for {guid, u} <- s.units, u.side == :skeech, u.kind == :unit, v = Context.creature(ctx, guid), v && v.alive?, here == nil or Army.dist(v.position, here) <= cc["hut_range"], do: {guid, u, v}

    pick =
      fn t ->
        Enum.find(candidates, fn {g, u, _} -> u.tier == t - 1 and (target == nil or g == target) and (t == 2 or u.line == line) end)
      end

    want = tier || if(pick.(2), do: 2, else: 3)

    cond do
      want == 3 and s.upgrades["skeech"][line] == 0 ->
        refuse(s, "the #{line} shrine is not taken")

      s.promo < Control.cost(control_cfg(), want) ->
        refuse(s, "#{s.promo} promotion points, #{Control.cost(control_cfg(), want)} needed")

      count_tier(s, want) >= cap_tier(s, want, cc) ->
        refuse(s, "the tier-#{want} cap is reached")

      true ->
        case pick.(want) do
          nil -> refuse(s, "no unit of the right tier near")
          {guid, u, v} -> do_promote(s, guid, u, v, line, want, ctx)
        end
    end
  end

  defp refuse(s, why) do
    Logger.warning("[Dungeon] War of the Wilds: promotion refused: #{why}", zone_id: @world)
    {[], s}
  end

  defp count_tier(s, t), do: Enum.count(s.units, fn {_g, u} -> u.side == :skeech and u.kind == :unit and u.tier == t end)
  defp cap_tier(s, 2, cc), do: cc["cap_tier2"] + cc["cap_per_node"] * Control.held(owners(s), :skeech)
  defp cap_tier(s, 3, cc), do: cc["cap_tier3"] + div(cc["cap_per_node"] * Control.held(owners(s), :skeech), 2)

  defp do_promote(s, guid, u, v, line, tier, ctx) do
    key =
      if tier == 2,
        do: @tier2_keys[line],
        else: elem(@tier3_keys[line], max(s.upgrades["skeech"][line] - 1, 0))

    cost = Control.cost(control_cfg(), tier)
    s = %{s | promo: s.promo - cost, units: Map.delete(s.units, guid)}
    {acts, s} = spawn_unit(s, key, v.position, %{role: :unit}, ctx)
    Logger.info("[Dungeon] War of the Wilds: promoted #{u.key} -> #{key} (#{s.promo} points left)", zone_id: @world)
    mechanic("promoted", "#{u.key} -> #{key}")
    {[{:despawn, guid}] ++ acts, s}
  end

  # -- the shrines ------------------------------------------------------------------------------------------------------------------------------
  #
  # The choice between a line's two upgrades is the client's own: the "Shrine Bar" aura of the line (Spell4 31782-31784) shows a bar with the two "Promote to ..." spells
  # (31785-31790), each of which takes the aura off again and tells the server 1 or 2. Who uses a shrine of the Skeech gets the bar; until a button is pressed the line keeps
  # its upgrade. A second use with the bar still open takes the other upgrade, as every use did before there was a bar (ours).

  defp shrine_key(s, guid), do: Enum.find_value(s.st.shrines, fn {k, sh} -> if sh.shrine == guid, do: k end)

  defp shrine_activate(player, guid, s, ctx) do
    case shrine_key(s, guid) do
      nil -> :ok
      key -> use_shrine(s, key, player, ctx)
    end
  end

  defp use_shrine(s, key, player, ctx) do
    sh = s.st.shrines[key]
    bar = shrine_bar(sh.line)

    cond do
      sh.state == :guarded ->
        :ok

      sh.state == :skeech and not Context.has_aura?(ctx, player.guid, bar) ->
        {[{:apply_aura, player.guid, bar}], s}

      true ->
        {acts, s} = claim_shrine(s, key, player.name, ctx)
        {acts ++ if(sh.state == :skeech, do: [], else: [{:apply_aura, player.guid, bar}]), s}
    end
  end

  defp shrine_bar(line), do: adventure()["spells"]["shrine_bars"][line]
  defp all_bars_off, do: for(line <- @lines, do: {:remove_aura, :players, shrine_bar(line)})

  # A button of a line's bar: the upgrade the line's tier-3 soldiers get from now on.
  defp pick_upgrade(s, caster, line, v, ctx) do
    if s.upgrades["skeech"][line] == 0 do
      {more, s} = refuse(s, "the #{line} shrine is not taken")
      {[{:remove_aura, caster, shrine_bar(line)} | more], s}
    else
      Logger.info("[Dungeon] War of the Wilds: the #{line} shrine's upgrade #{v} was picked",
        zone_id: @world
      )

      mechanic("shrine", "#{line} upgrade #{v} picked")
      hud(put_in(s.upgrades["skeech"][line], v), ctx, :players)
    end
  end

  # The group takes a shrine whose boss is down (or back from the Moodies); on a shrine it holds, activating again picks the other upgrade.
  defp claim_shrine(s, key, who, ctx) do
    sh = s.st.shrines[key]
    line = sh.line

    case sh.state do
      :guarded ->
        :ok

      :skeech ->
        v = if s.upgrades["skeech"][line] == 1, do: 2, else: 1
        mechanic("shrine", "#{key} upgrade #{v}")
        s = put_in(s.upgrades["skeech"][line], v)
        {a, s} = hud(s, ctx, :players)
        {a, s}

      _open_or_moodie ->
        s = put_in(s.st[:shrines][key], %{sh | state: :skeech, since: nil})
        s = put_in(s.upgrades["skeech"][line], 1)
        s = put_in(s.upgrades["moodie"][line], 0)
        s = add_points(s, Control.points(control_cfg(), :shrine))
        Logger.info("[Dungeon] War of the Wilds: #{who} took the #{key} shrine (#{line})", zone_id: @world)
        mechanic("shrine", "#{key} taken")
        {a, s} = hud(s, ctx, :players)
        {a, s}
    end
  end

  # -- the army: a tick ---------------------------------------------------------------------------------------------------------------------------

  @impl true
  def on_timer(:tick, _data, ctx) do
    s = state(ctx)

    cond do
      s.side == nil or s.complete -> :ok
      s.phase != :war -> {[{:timer, :tick, @tick_ms}], s}
      true -> war_tick(s, ctx)
    end
  end

  def on_timer({:respawn_champion, key}, _data, ctx) do
    s = state(ctx)
    if s.phase == :war and not s.complete, do: respawn_champion(key, s, ctx), else: :ok
  end

  def on_timer({:pad_gone, id}, _data, ctx) do
    s = state(ctx)

    case s.assist do
      %{id: ^id} -> {[{:despawn, {:spawned, :pads}}, {:public_event, :complete, adventure()["assist_event"], :failure}], %{s | assist: nil}}
      _ -> :ok
    end
  end

  def on_timer(:ai_pad_gone, _data, _ctx), do: [{:despawn, {:spawned, :pads}}]

  # The step still waits for the group: its line again.
  def on_timer({:intro_line, step}, _data, ctx) do
    s = state(ctx)
    sp = s.side && adv_side(s)

    if s.phase == :intro and
         AdventureChain.status(ctx, sp["intro_event"], sp["objectives"][step]) == :active do
      {who, text} = @intro_lines[step]
      {[{:yell, speaker(who, s), text}, {:timer, {:intro_line, step}, 60_000}], s}
    else
      :ok
    end
  end

  def on_timer({:briefing, text}, _data, ctx) do
    s = state(ctx)
    if s.phase == :intro, do: {[{:yell, speaker(:commander, s), text}], s}, else: :ok
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp war_tick(s, ctx) do
    t = now(ctx)
    dt = (t - s.last_tick) / 1000
    s = %{s | last_tick: t}
    cfg = control_cfg()
    held = Control.held(owners(s), :skeech)

    s = add_points(s, Control.hold(cfg, held, dt))
    {a1, s} = spawners(s, t, ctx)
    {a2, s} = army_tick(s, t, ctx)
    {a3, s} = champions_tick(s, t, ctx)
    {a4, s} = control_tick(s, t, ctx)
    {a5, s} = level_tick(s, ctx)
    {a6, s} = bars(s, ctx)
    {a7, s} = maybe_strategy(s, ctx)
    {a1 ++ a2 ++ a3 ++ a4 ++ a5 ++ a6 ++ a7 ++ [{:timer, :tick, @tick_ms}], s}
  end

  # Every control point held makes soldiers (the Skeech) or Moodies; the base and the lair make some too.
  defp spawners(s, t, ctx) do
    cfg = army_cfg()
    nodes = owners(s)
    sk_held = Control.held(nodes, :skeech)
    mo_held = Control.held(nodes, :moodie)
    sk_alive = Enum.count(s.units, fn {_g, u} -> u.side == :skeech and u.kind == :unit end)
    mo_alive = Enum.count(s.units, fn {_g, u} -> u.side == :moodie and u.kind == :unit end)
    sk_cap = Control.cap(cfg, :skeech, sk_held)
    mo_cap = Control.cap(cfg, :moodie, mo_held)

    sources =
      for {k, at} <- s.spawn_at, at <= t, do: k

    Enum.reduce(sources, {[], s, sk_alive, mo_alive}, fn k, {acts, s, sa, ma} ->
      {side, position, every} = spawner(s, k, cfg)

      cond do
        position == nil ->
          {acts, %{s | spawn_at: Map.put(s.spawn_at, k, t + every)}, sa, ma}

        side == :skeech and sa + cfg["spawn_per_node"] <= sk_cap ->
          {a, s} = squad(s, side, position, k, mo_held, t, every, ctx)
          {acts ++ a, s, sa + cfg["spawn_per_node"], ma}

        side == :moodie and ma + cfg["spawn_per_node"] <= mo_cap ->
          {a, s} = squad(s, side, position, k, mo_held, t, every, ctx)
          {acts ++ a, s, sa, ma + cfg["spawn_per_node"]}

        true ->
          {acts, %{s | spawn_at: Map.put(s.spawn_at, k, t + div(every, 4))}, sa, ma}
      end
    end)
    |> then(fn {acts, s, _, _} -> {acts, s} end)
  end

  # Who spawns at a source (a control point index, :base or :lair), where, and how often (`nil` side: nobody now).
  defp spawner(_s, :base, cfg), do: {:skeech, pos(places()["skeech_base"]["spawn"]), cfg["base_spawn_ms"]}

  defp spawner(s, :lair, cfg) do
    if s.st[:giant_moodie], do: {:moodie, pos(places()["moodie_base"]["spawn"]), cfg["base_spawn_ms"]}, else: {nil, nil, cfg["base_spawn_ms"]}
  end

  defp spawner(s, idx, cfg) when is_integer(idx) do
    case s.nodes[idx] do
      %{owner: :skeech, pos: p} -> {:skeech, p, cfg["spawn_ms"]}
      %{owner: :moodie, pos: p} -> {:moodie, p, cfg["spawn_ms"]}
      _ -> {nil, nil, cfg["spawn_ms"]}
    end
  end

  defp squad(s, side, position, k, mo_held, t, every, ctx) do
    cfg = army_cfg()
    n = cfg["spawn_per_node"]

    keys =
      if side == :skeech,
        do: List.duplicate("skeech_basic", n),
        else: Army.moodie_squad(mo_held, s.upgrades["moodie"], n)

    {acts, s} =
      keys
      |> Enum.with_index()
      |> Enum.reduce({[], s}, fn {key, i}, {acts, s} ->
        {x, y, z} = position
        {a, s} = spawn_unit(s, key, {x + 2.0 * i, y, z + 1.5 * i}, %{role: :unit}, ctx)
        {acts ++ a, s}
      end)

    {acts, %{s | spawn_at: Map.put(s.spawn_at, k, t + every)}}
  end

  # The units fight and march. The exchange is scripted (see `Army`).
  defp army_tick(s, t, ctx) do
    cfg = army_cfg()
    views = for {guid, u} <- s.units, v = Context.creature(ctx, guid), v.alive?, do: {guid, u, v}
    gone = for {guid, _u} <- s.units, not Enum.any?(views, fn {g, _, _} -> g == guid end), do: guid
    s = %{s | units: Map.drop(s.units, gone)}

    units =
      for {guid, u, v} <- views do
        %{guid: guid, side: u.side, pos: v.position, dps: unit_dps(u, s, ctx), range: unit_range(u, cfg)}
      end ++ structures(s, ctx)

    scale = %{skeech: scale(ctx), moodie: scale(ctx)}
    damage = Army.exchange(units, tick_ms: cfg["tick_ms"], scale: scale)
    hurts = for {guid, dmg} <- damage, dmg > 0, do: {:hurt, guid, dmg, nil}

    {orders, s} = orders(s, views, units, t, ctx)
    {hurts ++ orders, s}
  end

  defp scale(ctx), do: army_cfg()["difficulty_scale"][diff(ctx)]

  defp unit_range(u, cfg) do
    cond do
      u.kind == :champion -> cfg["champion_range"]
      u.line == "magic" -> cfg["range"]["magic"]
      u.line == "hunt" -> cfg["range"]["hunt"]
      u.line == "battle" -> cfg["range"]["battle"]
      true -> cfg["range"]["basic"]
    end
  end

  defp unit_dps(%{kind: :champion}, _s, _ctx), do: army_cfg()["champion_dps"]
  defp unit_dps(%{kind: :guard}, _s, _ctx), do: army_cfg()["guardian_dps"]

  defp unit_dps(u, s, _ctx) do
    base = army_cfg()["dps"][to_string(u.tier)]
    if u.side == :skeech, do: base * (1 + army_cfg()["level_bonus"] * s.level), else: base * (1 + 0.03 * Control.held(owners(s), :moodie))
  end

  # The Queen, the Chieftain and the Giant Totems are part of the exchange: the first two hit, all four are hit.
  defp structures(s, ctx) do
    cfg = army_cfg()
    st = s.st

    list = [
      {st[:queen], :skeech, cfg["queen_dps"], cfg["queen_range"], 0.0},
      {st[:chieftain], :moodie, cfg["chieftain_dps"], cfg["chieftain_range"], 0.0},
      {st[:giant_skeech], :skeech, 0, 0, cfg["totem_range"]},
      {st[:giant_moodie], :moodie, 0, 0, cfg["totem_range"]}
    ]

    for {guid, side, dps, range, radius} <- list, guid != nil, v = Context.creature(ctx, guid), v.alive? do
      %{guid: guid, side: side, pos: v.position, dps: dps, range: range, radius: radius}
    end
  end

  # Where the armies go: the Skeech to the first control point they do not hold (the lair when they hold all), the Moodies to the Skeech-held one nearest the lair
  # (the Skeech base when they hold none). A unit that is fighting stays; one that has stood still for a while is sent again.
  defp orders(s, views, all, t, _ctx) do
    cfg = army_cfg()
    nodes = owners(s)
    sk_front = front_position(s, Control.skeech_front(nodes), :skeech)
    mo_front = front_position(s, Control.moodie_front(nodes), :moodie)

    Enum.reduce(views, {[], s}, fn {guid, u, v}, {acts, s} ->
      cond do
        u.kind != :unit ->
          {acts, s}

        Army.any_near?(all, if(u.side == :skeech, do: :moodie, else: :skeech), v.position, unit_range(u, cfg) + cfg["engage_pad"]) ->
          {acts, s}

        t - u.ordered_at < cfg["rest_ms"] ->
          {acts, s}

        true ->
          target = if u.side == :skeech, do: sk_front, else: mo_front

          if Army.dist(v.position, target) > 7.0 do
            spot = Army.spot(target, guid, 6.0)

            {acts ++ [march(guid, v.position, spot, cfg["speed"], cfg["rest_ms"])],
             %{s | units: Map.put(s.units, guid, %{u | ordered_at: t, target: target})}}
          else
            {acts, s}
          end
      end
    end)
  end

  # A unit walks by the roads (`Army.way/3`), not through the hills. It is sent on every `every` ms, so it is told twice the way it walks in that time.
  defp march(guid, from, spot, speed, every) do
    {:move_path, guid,
     roads() |> Army.way(from, spot) |> Army.ahead(from, 2 * speed * every / 1000), speed}
  end

  @doc "The network of the roads, built at the first order and kept for all zones (until the data are loaded anew)."
  def roads do
    data = places()["roads"]

    case :persistent_term.get({__MODULE__, :roads}, nil) do
      {^data, network} ->
        network

      _ ->
        network = Army.network(data)
        :persistent_term.put({__MODULE__, :roads}, {data, network})
        network
    end
  end

  defp front_position(_s, :lair, _side), do: pos(places()["moodie_base"]["totem"]) |> Army.toward(pos(places()["moodie_base"]["spawn"]), 10.0)
  defp front_position(_s, :base, _side), do: pos(places()["skeech_base"]["totem"])
  defp front_position(s, idx, _side) when is_integer(idx), do: s.nodes[idx].pos

  # -- the control points: Moodies take back, guards come back ------------------------------------------------------------------------------------

  defp control_tick(s, t, ctx) do
    cfg = army_cfg()
    players = Enum.filter(Context.players(ctx), & &1.alive?)
    live = for {guid, u} <- s.units, v = Context.creature(ctx, guid), v.alive?, do: %{guid: guid, side: u.side, kind: u.kind, pos: v.position}

    Enum.reduce(s.nodes, {[], s}, fn {idx, n}, {acts, s} ->
      case n.owner do
        :skeech -> recapture(s, idx, n, live, players, t, cfg, ctx, acts)
        :neutral -> claim(s, idx, n, live, players, t, cfg, ctx, acts)
        _ -> regarrison(s, idx, n, live, players, t, cfg, ctx, acts)
      end
    end)
    |> then(fn {a, s} -> shrines_tick(a, s, live, players, t, ctx) end)
  end

  # Moodies that stand at a Skeech control point for 12 s with no Skeech unit and no player near take it.
  defp recapture(s, idx, n, live, players, t, cfg, ctx, acts) do
    rc = cfg["recapture"]
    moodies = Enum.any?(live, &(&1.side == :moodie and &1.kind in [:unit, :champion] and Army.dist(&1.pos, n.pos) <= rc["range"]))
    contested = Enum.any?(live, &(&1.side == :skeech and Army.dist(&1.pos, n.pos) <= rc["safe_range"])) or Enum.any?(players, &(Army.dist(&1.position, n.pos) <= rc["safe_range"]))

    cond do
      moodies and not contested ->
        since = Map.get(s.recapture, idx, t)

        if t - since >= rc["ms"] do
          {a, s} = put_node(s, idx, :moodie, ctx)
          {g, s} = spawn_guards(s, idx, :moodie, ctx)
          s = %{s | recapture: Map.delete(s.recapture, idx)}
          Logger.info("[Dungeon] War of the Wilds: the Moodies took back control point #{idx}", zone_id: @world)
          mechanic("recaptured", "control point #{idx}")
          {more, s} = after_change(s, ctx)
          {acts ++ a ++ g ++ more, s}
        else
          {acts, %{s | recapture: Map.put(s.recapture, idx, since)}}
        end

      true ->
        {acts, %{s | recapture: Map.delete(s.recapture, idx)}}
    end
  end

  # A neutral control point goes to the Moodies when one of their soldiers or champions has stood at it for 24 s (twice the time of taking one back) with no Skeech unit and no
  # player near ([AW]: "the enemy team will use the time to get more totems than you").
  defp claim(s, idx, n, live, players, t, cfg, ctx, acts) do
    rc = cfg["recapture"]
    key = {:claim, idx}
    moodies = Enum.any?(live, &(&1.side == :moodie and &1.kind in [:unit, :champion] and Army.dist(&1.pos, n.pos) <= rc["range"]))
    contested = Enum.any?(live, &(&1.side == :skeech and Army.dist(&1.pos, n.pos) <= rc["safe_range"])) or Enum.any?(players, &(Army.dist(&1.position, n.pos) <= rc["safe_range"]))

    cond do
      moodies and not contested ->
        since = Map.get(s.recapture, key, t)

        if t - since >= rc["ms"] * 2 do
          {a, s} = put_node(s, idx, :moodie, ctx)
          s = %{s | recapture: Map.delete(s.recapture, key)}
          Logger.info("[Dungeon] War of the Wilds: the Moodies took control point #{idx}", zone_id: @world)
          mechanic("claimed", "control point #{idx}")
          {more, s} = after_change(s, ctx)
          {acts ++ a ++ more, s}
        else
          {acts, %{s | recapture: Map.put(s.recapture, key, since)}}
        end

      true ->
        {acts, %{s | recapture: Map.delete(s.recapture, key)}}
    end
  end

  # A Moodie-held control point whose guards are gone gets new ones after a while when nobody is near.
  defp regarrison(s, idx, n, live, players, t, cfg, ctx, acts) do
    node = node_data(idx)

    cond do
      n.owner != :moodie or not node["guarded"] -> {acts, s}
      guards_alive(s, idx) > 0 -> {acts, %{s | guard_gone: Map.delete(s.guard_gone, idx)}}
      Enum.any?(live ++ Enum.map(players, &%{pos: &1.position}), &(Army.dist(&1.pos, n.pos) <= cfg["guard"]["clear_range"] * 2)) -> {acts, s}
      true ->
        since = Map.get(s.guard_gone, idx, t)

        if t - since >= cfg["guard"]["respawn_ms"] do
          {g, s} = spawn_guards(s, idx, :moodie, ctx)
          {acts ++ g, %{s | guard_gone: Map.delete(s.guard_gone, idx)}}
        else
          {acts, %{s | guard_gone: Map.put(s.guard_gone, idx, since)}}
        end
    end
  end

  # An open shrine falls to the Moodies when a champion stands at it for 12 s with no player near.
  defp shrines_tick(acts, s, live, players, t, ctx) do
    cfg = control_cfg()["shrine"]

    Enum.reduce(s.st.shrines, {acts, s}, fn {key, sh}, {acts, s} ->
      v = sh.shrine && Context.creature(ctx, sh.shrine)

      if sh.state in [:open, :skeech] and v do
        champ = Enum.any?(live, &(&1.kind == :champion and Army.dist(&1.pos, v.position) <= cfg["range"]))
        player = Enum.any?(players, &(Army.dist(&1.position, v.position) <= cfg["range"] * 1.5))

        cond do
          champ and not player and sh.since != nil and t - sh.since >= cfg["recapture_ms"] ->
            s = put_in(s.st[:shrines][key], %{sh | state: :moodie, since: nil})
            s = put_in(s.upgrades["moodie"][sh.line], 1)
            s = put_in(s.upgrades["skeech"][sh.line], 0)
            mechanic("shrine", "#{key} taken by the Moodies")
            {a, s} = hud(s, ctx, :players)
            {acts ++ [{:remove_aura, :players, shrine_bar(sh.line)} | a], s}

          champ and not player ->
            {acts, put_in(s.st[:shrines][key], %{sh | since: sh.since || t})}

          true ->
            {acts, put_in(s.st[:shrines][key], %{sh | since: nil})}
        end
      else
        {acts, s}
      end
    end)
  end

  # -- the champions -------------------------------------------------------------------------------------------------------------------------------

  defp spawn_champions(s, ctx) do
    side_cfg = adv_side(s)
    roster = champion_cfg()["roster"][side_cfg["champions"]]
    team = Application.get_env(:bezgelor_world, :wotw_team) || pick_team(roster, champion_cfg()["team"])
    team = Enum.map(team, fn t -> if is_binary(t), do: Enum.find(roster, &(&1["key"] == t)), else: t end)
    champs = Map.new(team, fn t -> {t["key"], %{guid: nil, cid: champion_cid(t, ctx), healer: t["healer"], heal: t["heal"], respawn_at: nil, ordered_at: now(ctx) - 60_000}} end)
    s = %{s | champions: champs}

    Enum.reduce(Map.keys(champs), {[], s}, fn key, {acts, s} ->
      {a, s} = spawn_champion(key, s, ctx)
      {acts ++ a, s}
    end)
  end

  defp champion_cid(t, ctx), do: if(veteran?(ctx) and t["veteran"], do: t["veteran"], else: t["creature"])

  defp spawn_champion(key, s, ctx) do
    ch = s.champions[key]
    base = pos(places()["moodie_base"]["champions"])
    {x, y, z} = Army.spot(base, key, 6.0)
    faction = enemy_faction(s, ctx)
    s = push_pending(s, ch.cid, %{kind: :champion, key: key})
    {[{:spawn, ch.cid, {x, y, z}, %{tag: :champions, faction: faction, level: level(ctx), aggro: false}}], s}
  end

  defp respawn_champion(key, s, ctx) do
    if s.champions[key] && s.champions[key].respawn_at do
      {a, s} = spawn_champion(key, put_in(s.champions[key][:respawn_at], nil), ctx)
      {a, s}
    else
      :ok
    end
  end

  # The champions roam as a group to an open shrine, else to the control point they do not hold that is nearest their lair (the Skeech base when there is none); one that stands at
  # something it can take stays there until it has (or is driven off); they heal each other.
  defp champions_tick(s, t, ctx) do
    cfg = champion_cfg()
    goal = champion_goal(s, ctx)

    live =
      for {key, ch} <- s.champions, ch.guid, v = Context.creature(ctx, ch.guid), v.alive?, do: {key, ch, v}

    {orders, s} =
      Enum.reduce(live, {[], s}, fn {key, ch, v}, {acts, s} ->
        busy? = v.in_combat? or capturing?(s, v.position, ctx)

        if not busy? and t - ch.ordered_at >= cfg["rules"]["push_ms"] and Army.dist(v.position, goal) > 8.0 do
          spot = Army.spot(goal, key, cfg["rules"]["spread"])

          {acts ++ [march(ch.guid, v.position, spot, 6.5, cfg["rules"]["push_ms"])],
           put_in(s.champions[key][:ordered_at], t)}
        else
          {acts, s}
        end
      end)

    {heals, s} = champion_heals(s, live, t, cfg)
    {orders ++ heals, s}
  end

  # Is a champion standing at a Skeech control point or an open shrine (so it is taking it)?
  defp capturing?(s, position, ctx) do
    rc = army_cfg()["recapture"]["range"]

    Enum.any?(s.nodes, fn {_i, n} -> n.owner in [:skeech, :neutral] and Army.dist(n.pos, position) <= rc end) or
      Enum.any?(s.st.shrines, fn {_k, sh} ->
        sh.state in [:open, :skeech] and sh.shrine != nil and
          case Context.creature(ctx, sh.shrine) do
            nil -> false
            v -> Army.dist(v.position, position) <= rc
          end
      end)
  end

  # An open shrine (its boss is down and nobody has taken it) is worth more than a control point; else the point they do not hold that is nearest their lair (a neutral one is
  # claimed, a Skeech one taken back); the Skeech base when they hold them all.
  defp champion_goal(s, ctx) do
    open =
      Enum.find_value(s.st.shrines, fn {_k, sh} ->
        if sh.state == :open and sh.shrine != nil, do: Context.creature(ctx, sh.shrine)
      end)

    cond do
      open ->
        open.position

      idx = s.nodes |> Enum.filter(fn {_i, n} -> n.owner != :moodie end) |> Enum.map(&elem(&1, 0)) |> Enum.max(fn -> nil end) ->
        s.nodes[idx].pos

      true ->
        pos(places()["skeech_base"]["totem"])
    end
  end

  # Medics and the Healer Spellslinger heal the weakest champion in reach every few seconds (the heals are scripted: a creature's spell does not pick its allies).
  defp champion_heals(s, live, t, cfg) do
    last = s.heal_at

    if t - last < cfg["heal_ms"] do
      {[], s}
    else
      healers = for {_k, ch, v} <- live, ch.healer, ch.heal > 0, do: {ch, v}

      acts =
        for {ch, hv} <- healers,
            {_k, _c, av} <- live,
            av.guid != hv.guid,
            Army.dist(av.position, hv.position) <= cfg["heal_range"],
            av.health < av.max_health,
            do: {:set_health, av.guid, min(av.health + round(av.max_health * ch.heal), av.max_health)}

      {acts, %{s | heal_at: t}}
    end
  end

  # -- the level ------------------------------------------------------------------------------------------------------------------------------------

  defp add_points(s, n), do: %{s | points: s.points + n}

  # The level and progress moved: tell the HUD; a new level changes the Chieftain's damage.
  defp level_tick(s, ctx) do
    cfg = control_cfg()
    lvl = Control.level(cfg, s.points)

    if lvl != s.level do
      Logger.info("[Dungeon] War of the Wilds: army level #{lvl}", zone_id: @world)
      mechanic("level", "level #{lvl}")
      s = %{s | level: lvl}
      {hud_acts, s} = hud(s, ctx, :players)
      {hud_acts ++ [{:set_damage_scale, s.st[:chieftain], dark_scale(s, ctx)}], s}
    else
      hud(s, ctx, :players)
    end
  end

  # The Chieftain's damage: the retail formula (scale 1.0 on both tiers, like the other bosses) times the level's factor
  # (derived: Dark Energy's gated effects) and the adventure's damage value (`Script.HeldHazards`).
  defp dark_scale(s, ctx), do: max(HeldHazards.place(@world, diff(ctx)) * Control.dark_energy(control_cfg(), s.level), 0.001)

  # The bars: the Totems' health, from the creatures'.
  defp bars(s, ctx) do
    adv = adventure()
    st = s.st

    pct = fn guid ->
      case guid && Context.creature(ctx, guid) do
        nil -> nil
        v -> max(round(v.health_pct), if(v.alive?, do: 1, else: 0))
      end
    end

    sk = pct.(st[:giant_skeech]) || s.hp.skeech
    mo = pct.(st[:giant_moodie]) || s.hp.moodie

    acts =
      (if sk != s.hp.skeech, do: [{:public_event, :set, adv["main_event"], {adv["objectives"]["skeech_health"], sk}}], else: []) ++
        if mo != s.hp.moodie do
          [{:public_event, :set, adv["main_event"], {adv["objectives"]["moodie_health"], mo}}, {:public_event, :set, adv["main_event"], {adv["objectives"]["destroy"], 100 - mo}}]
        else
          []
        end

    {acts, %{s | hp: %{skeech: sk, moodie: mo}}}
  end

  # -- the HUD (the client's NWADV_* LuaEvents) ----------------------------------------------------------------------------------------------------

  # Send what changed since the last time (all of it to `who`).
  defp hud(s, _ctx, who) do
    l = adventure()["lua"]
    nodes = owners(s)

    want = [
      {:show, l["show"], []},
      {:level, l["level"], [s.level]},
      {:progress, l["progress"], [Control.progress(control_cfg(), s.points)]},
      {:skeech, l["skeech_bases"], [Control.held(nodes, :skeech)]},
      {:moodie, l["moodie_bases"], [Control.held(nodes, :moodie)]},
      {:battle, l["battle_shrine"], [s.upgrades["skeech"]["battle"], s.upgrades["moodie"]["battle"]]},
      {:magic, l["magic_shrine"], [s.upgrades["skeech"]["magic"], s.upgrades["moodie"]["magic"]]},
      {:hunt, l["hunt_shrine"], [s.upgrades["skeech"]["hunt"], s.upgrades["moodie"]["hunt"]]},
      {:kdr, l["kdr"], [s.kills, s.deaths]}
    ]

    acts = for {k, id, args} <- want, s.reported[k] != args, do: {:lua_event, who, id, args}
    {acts, %{s | reported: Map.new(want, fn {k, _, args} -> {k, args} end)}}
  end

  # -- strategy objectives (events 175 / 176) ---------------------------------------------------------------------------------------------------

  defp maybe_strategy(%{phase: :war} = s, ctx) do
    cfg = adventure()["strategy"]
    st = s.strategy

    info = %{done: st.done, captures: s.captures, since_ms: now(ctx) - st.since, running: st.running}

    if Strategy.due?(cfg, diff(ctx), info), do: begin_strategy(s, nil, ctx), else: {[], s}
  end

  defp maybe_strategy(s, _ctx), do: {[], s}

  # Start one strategy objective: `key` fixed (a GM, tests) or picked at random.
  defp begin_strategy(s, key, ctx) do
    cfg = adventure()["strategy"]
    st = s.strategy
    key = key || Strategy.pick(cfg, st.used)
    sp = adv_side(s)

    if key == nil do
      {[], s}
    else
      obj = sp["strategy"][key]
      ev = sp["strategy_event"]
      Logger.info("[Dungeon] War of the Wilds: strategy objective #{key} (#{obj})", zone_id: @world)
      mechanic("strategy", key)

      {extra, s} = strategy_setup(key, s, ctx)
      st = %{s.strategy | running: true, current: key, used: [key | st.used], objective: obj, event: ev, done: st.done + 1}
      acts = [{:public_event, :start, ev}, {:public_event, :activate, ev, obj}, {:yell, commander_unit(s), "#{commander_line(key, s)}"}]
      {acts ++ extra, %{s | strategy: st}}
    end
  end

  defp commander_unit(_s), do: {:spawned, :commander}

  defp commander_line(key, s) do
    name = adv_side(s)["commander_name"]
    what = %{"nodes5" => "capture five Energy Nodes", "champions4" => "defeat four enemy champions", "moodies20" => "cut down twenty Moodies", "shrine" => "take an Ancient Shrine", "survive" => "keep everyone alive", "targeted" => "bring down the marked champion", "nodes3" => "capture three Energy Nodes"}
    "#{name}: Strategy - #{what[key]}!"
  end

  # "Kill the targeted champion": one live champion is marked (the commander says who).
  defp strategy_setup("targeted", s, ctx) do
    live = for {key, ch} <- s.champions, ch.guid, v = Context.creature(ctx, ch.guid), v.alive?, do: {key, ch.guid, v.name}

    case live do
      [] -> {[], put_in(s.strategy[:target], nil)}
      list ->
        {_key, guid, name} = Enum.random(list)
        {[{:yell, commander_unit(s), "Target: #{name}!"}], put_in(s.strategy[:target], guid)}
    end
  end

  defp strategy_setup(_key, s, _ctx), do: {[], s}

  # -- the events -------------------------------------------------------------------------------------------------------------------------------

  @impl true
  def on_public_event_finish(event, result, ctx) do
    s = state(ctx)
    adv = adventure()

    cond do
      s.side == nil -> :ok
      event == adv["main_event"] -> finished_main(result, s, ctx)
      event == adv_side(s)["intro_event"] and result == :success -> begin_war(s, ctx)
      event == adv_side(s)["strategy_event"] -> strategy_finished(result, s, ctx)
      event == adv["assist_event"] -> :ok
      true -> :ok
    end
  end

  @impl true
  def on_public_event_objective(event, objective, status, _count, ctx) do
    s = state(ctx)

    cond do
      s.side == nil or s.complete -> :ok
      event == adv_side(s)["intro_event"] -> intro_objective(objective, status, s, ctx)
      event == adv_side(s)["strategy_event"] and status == :failed and objective == s.strategy.objective -> strategy_failed(s, ctx)
      true -> :ok
    end
  end

  # The first totem built shows the HUD ([AW]: "once you get your first totem a counter will appear"); following the professor out of the cave sends the other one away.
  defp intro_objective(objective, :succeeded, s, ctx) do
    ob = adv_side(s)["objectives"]

    {actions, s} =
      cond do
        objective == ob["build"] ->
          hud(%{s | reported: %{}}, ctx, :players)

        objective == ob["follow"] and s.intro_cave ->
          {[{:despawn, s.intro_cave}], %{s | intro_cave: nil}}

        true ->
          {[], s}
      end

    {actions ++ next_lines(objective, s), s}
  end

  defp intro_objective(_objective, _status, _s, _ctx), do: :ok

  # The line of the step after this one, once its people have arrived; after the talk with the commander the briefing.
  defp next_lines(objective, s) do
    sp = adv_side(s)

    chain =
      List.flatten(hd(adventure()["events"][to_string(sp["intro_event"])]["variants"])["chain"])

    following = Enum.at(chain, (Enum.find_index(chain, &(&1 == objective)) || length(chain)) + 1)

    case Enum.find(sp["objectives"], fn {_step, id} -> id == following end) do
      {"briefing", _} -> for {ms, text} <- @briefing, do: {:timer, {:briefing, text}, ms}
      {step, _} when is_map_key(@intro_lines, step) -> [{:timer, {:intro_line, step}, 1_500}]
      _ -> []
    end
  end

  # (Once the group has followed the professor outside, the one in the cave is gone; the commander at the base comes with the war.)
  defp speaker(:cave, s), do: s.intro_cave
  defp speaker(:outside, s), do: {:creature_id, adv_side(s)["professor"]}
  defp speaker(:commander, s), do: {:creature_id, adv_side(s)["commander"]}

  # (Done already: "Don't Die" counted at the win, whose advance finishes the event.)
  defp strategy_finished(_result, %{strategy: %{running: false}} = s, _ctx), do: {[], s}

  defp strategy_finished(:success, s, ctx) do
    st = s.strategy
    Logger.info("[Dungeon] War of the Wilds: strategy objective #{st.current} done", zone_id: @world)
    mechanic("strategy", "#{st.current} done")
    {more, s} = {[], %{s | optionals: s.optionals + 1, strategy: %{st | running: false, current: nil, since: now(ctx)}}}
    {more, s}
  end

  defp strategy_finished(_result, s, ctx), do: strategy_failed(s, ctx)

  defp strategy_failed(%{strategy: %{running: false}} = s, _ctx), do: {[], s}

  defp strategy_failed(s, ctx) do
    st = s.strategy
    Logger.info("[Dungeon] War of the Wilds: strategy objective #{st.current} failed", zone_id: @world)
    mechanic("strategy", "#{st.current} failed")
    {[], %{s | strategy: %{st | running: false, current: nil, since: now(ctx)}}}
  end

  # -- deaths -------------------------------------------------------------------------------------------------------------------------------------

  @impl true
  def on_unit_death(%{type: :player}, _killer, ctx) do
    s = state(ctx)

    if s.phase == :war and not s.complete do
      s = %{s | deaths: s.deaths + 1}
      {hud_acts, s} = hud(s, ctx, :players)
      fail = if s.strategy.running and s.strategy.current == "survive", do: [{:public_event, :fail, s.strategy.event, s.strategy.objective}], else: []
      {hud_acts ++ fail, s}
    else
      :ok
    end
  end

  def on_unit_death(%{type: :creature, guid: guid} = unit, killer, ctx) do
    s = state(ctx)

    cond do
      s.phase != :war or s.complete -> :ok
      guid == s.st[:giant_moodie] -> victory(s, ctx)
      guid == s.st[:giant_skeech] -> defeat(s, ctx)
      guid == s.st[:chieftain] -> :ok
      Map.has_key?(s.units, guid) -> unit_died(Map.fetch!(s.units, guid), guid, killer, s, ctx)
      true -> boss_died(unit, s, ctx)
    end
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  defp unit_died(%{kind: :champion} = u, guid, killer, s, ctx) do
    s = %{s | units: Map.delete(s.units, guid)}
    key = u.key
    tagged = tagged?(killer, guid, ctx)
    cfg = control_cfg()

    s = if tagged, do: add_points(%{s | kills: s.kills + 1, promo: s.promo + Control.promotion(cfg, :champion)}, Control.points(cfg, :champion)), else: s
    ch = Map.put(s.champions[key], :guid, nil) |> Map.put(:respawn_at, now(ctx) + champion_cfg()["respawn_ms"])
    s = %{s | champions: Map.put(s.champions, key, ch)}
    Logger.info("[Dungeon] War of the Wilds: champion #{key} down (#{s.kills} kills, #{s.deaths} deaths, tagged: #{tagged})", zone_id: @world)
    mechanic("champion down", key)
    {hud_acts, s} = hud(s, ctx, :players)
    {adv, s} = champion_credit(s, guid, tagged)
    {hud_acts ++ adv ++ [{:timer, {:respawn_champion, key}, champion_cfg()["respawn_ms"]}], s}
  end

  defp unit_died(%{side: :moodie, kind: kind}, guid, _killer, s, _ctx) do
    s = %{s | units: Map.delete(s.units, guid), moodie_kills: s.moodie_kills + 1}
    s = if kind == :unit and rem(s.moodie_kills, 5) == 0, do: add_points(s, Control.points(control_cfg(), {:moodies, 5})), else: s
    {[], s}
  end

  defp unit_died(_u, guid, _killer, s, _ctx), do: {[], %{s | units: Map.delete(s.units, guid)}}

  # A champion kill counts for the group when a player killed it or had tagged it (a player within 45 of where it fell: the patch of 2014-06-17, [OC]).
  defp tagged?(killer, guid, ctx) do
    killer_player? = killer != nil and Context.player(ctx, killer) != nil

    near? =
      case Context.creature(ctx, guid) do
        nil -> true
        v -> Enum.any?(Context.players(ctx), &(Army.dist(&1.position, v.position) <= 45.0))
      end

    killer_player? or near?
  end

  # A champion kill advances "Kill champions" and, when it is the marked one, "Kill the targeted champion".
  defp champion_credit(s, guid, tagged) do
    st = s.strategy

    cond do
      not st.running or not tagged -> {[], s}
      st.current == "champions4" -> {[{:public_event, :advance, st.event, st.objective, 1}], s}
      st.current == "targeted" and st.target == guid -> {[{:public_event, :advance, st.event, st.objective, 1}], put_in(s.strategy[:target], nil)}
      true -> {[], s}
    end
  end

  # A shrine boss fell: its shrine appears where it stood.
  defp boss_died(unit, s, ctx) do
    case Enum.find(s.st.shrines, fn {_k, sh} -> sh.boss == unit.guid end) do
      nil ->
        :ok

      {key, sh} ->
        sh_cid = places()["shrines"][key]["shrine"]
        Logger.info("[Dungeon] War of the Wilds: the #{key} boss is down; its shrine stands", zone_id: @world)
        mechanic("boss down", key)
        s = push_pending(s, sh_cid, %{kind: :shrine, key: key})
        s = put_in(s.st[:shrines][key], %{sh | state: :open})
        {[{:spawn, sh_cid, unit.position, %{tag: :shrines, faction: 219, level: level(ctx)}}], s}
    end
  end

  # -- spells and signals ------------------------------------------------------------------------------------------------------------------------

  @impl true
  def on_signal(name, data, ctx), do: signal(to_string(name), data, state(ctx), ctx)

  # A player's spell: a promotion, a request for assistance, an answer.
  defp signal("spell", %{caster: caster, spell: spell, targets: targets}, s, ctx) do
    sp = adventure()["spells"]

    cond do
      s.phase != :war ->
        {[], s}

      spell == sp["request_assist"] ->
        request_assist(caster, s, ctx)

      spell == sp["assist_ally"] ->
        assist_ally(caster, s, ctx)

      true ->
        case {upgrade_of(sp, spell), promotion_of(sp, spell)} do
          {{line, v}, _} -> pick_upgrade(s, caster, line, v, ctx)
          {nil, {line, tier}} -> promote(s, caster, List.first(targets), line, tier, ctx)
          {nil, nil} -> {[], s}
        end
    end
  end

  defp signal("champion_assist", %{guid: guid, pos: p}, s, ctx) do
    # the pad of the champion that asked: the others come to it
    others =
      for {_k, ch} <- s.champions,
          ch.guid && ch.guid != guid,
          v = Context.creature(ctx, ch.guid),
          do: {ch.guid, v.position}

    mechanic("assist", "champions")
    pad = champion_pad_cid()

    {pad_acts, s} =
      {[{:spawn, pad, p, %{tag: :pads, faction: 219, level: level(ctx)}}],
       push_pending(s, pad, %{kind: :pad_ai})}

    moves =
      for {g, from} <- others,
          do:
            {:move_path, g, Army.way(roads(), from, Army.spot(p, g, 4.0)),
             champion_cfg()["assist_speed"]}

    {pad_acts ++ moves ++ [{:timer, :ai_pad_gone, 20_000}], s}
  end

  defp signal("skip_intro", _data, %{phase: :intro} = s, ctx) do
    sp = adv_side(s)
    {a, s} = begin_war(s, ctx)
    {a ++ [{:public_event, :complete, sp["intro_event"], :success}], s}
  end

  defp signal("capture_" <> n, _data, s, ctx), do: int(n, s, fn i -> if s.nodes[i] && s.nodes[i].owner != :skeech, do: took(s, i, ctx, "GM"), else: {[], s} end)

  defp signal("moodie_" <> n, _data, s, ctx) do
    int(n, s, fn i ->
      if s.nodes[i] && s.nodes[i].owner != :moodie do
        {a, s} = put_node(s, i, :moodie, ctx)
        {more, s} = after_change(s, ctx)
        {a ++ more, s}
      else
        {[], s}
      end
    end)
  end

  defp signal("level_" <> n, _data, s, ctx), do: int(n, s, fn l -> level_tick(%{s | points: l * control_cfg()["progress_per_level"] / 1}, ctx) end)
  defp signal("points_" <> n, _data, s, _ctx), do: int(n, s, fn p -> {[], add_points(s, p)} end)
  defp signal("kills_" <> n, _data, s, ctx), do: int(n, s, fn k -> hud(%{s | kills: s.kills + k}, ctx, :players) end)
  defp signal("deaths_" <> n, _data, s, ctx), do: int(n, s, fn k -> hud(%{s | deaths: s.deaths + k}, ctx, :players) end)
  defp signal("strategy", _data, s, ctx), do: begin_strategy(s, nil, ctx)
  defp signal("strategy_" <> key, _data, s, ctx), do: begin_strategy(s, key, ctx)
  # Every source of soldiers is due now (the GM's muster: the next tick raises the armies).
  defp signal("squad_at", {_, _, _} = at, s, ctx), do: spawn_unit(s, "moodie_basic", at, %{role: :unit}, ctx)
  defp signal("muster", _data, s, ctx), do: {[], %{s | spawn_at: Map.new(s.spawn_at, fn {k, _} -> {k, now(ctx) - 1} end)}}
  defp signal("win", _data, s, ctx), do: victory(s, ctx)
  defp signal("lose", _data, s, ctx), do: defeat(s, ctx)

  defp signal("shrine_" <> key, _data, s, ctx) do
    case s.st[:shrines] && s.st.shrines[key] do
      %{state: :guarded} = sh when sh.boss != nil -> {[{:kill, sh.boss}], s}
      nil -> {[], s}
      _ -> claim_shrine(s, key, "GM", ctx)
    end
  end

  defp signal(_name, _data, s, _ctx), do: {[], s}

  defp int(text, s, fun) do
    case Integer.parse(text) do
      {n, ""} -> fun.(n)
      _ -> {[], s}
    end
  end

  defp promotion_of(sp, spell) do
    t2 = Enum.find_value(sp["promote_tier2"], fn {line, id} -> if id == spell, do: {line, 2} end)

    t2 ||
      Enum.find_value(sp["promote_tier3"], fn {line, ids} -> if spell in ids, do: {line, 3} end)
  end

  # The line and the upgrade (1 or 2) a button of a shrine's bar stands for.
  defp upgrade_of(sp, spell) do
    Enum.find_value(sp["shrine_picks"], fn {line, ids} ->
      if i = Enum.find_index(ids, &(&1 == spell)), do: {line, i + 1}
    end)
  end

  defp champion_pad_cid, do: creatures_cfg()["pad_ai"]

  # A player asks for help: a pad at their feet and 25 s for the others to answer (events 165 / objective 443; the optional objective 462 counts the request).
  defp request_assist(caster, s, ctx) do
    adv = adventure()
    t = now(ctx)
    p = Context.player(ctx, caster)

    cond do
      p == nil or not p.alive? -> {[], s}
      s.assist != nil -> {[], s}
      t < Map.get(s.assist_cd, caster, t - 1) -> {[], s}
      true ->
        id = :erlang.unique_integer([:positive])
        pad = creatures_cfg()["pad_player"]
        mechanic("assist", "requested")
        Logger.info("[Dungeon] War of the Wilds: #{p.name} requests assistance", zone_id: @world)
        s = push_pending(%{s | assist: %{id: id, pos: p.position, by: caster, pad: nil}, assist_cd: Map.put(s.assist_cd, caster, t + 45_000)}, pad, %{kind: :pad})
        {[{:spawn, pad, p.position, %{tag: :pads, faction: 219, level: level(ctx)}}, {:public_event, :start, adv["assist_event"]}, {:public_event, :advance, adv["main_event"], adv["request_objective"], 1}, {:timer, {:pad_gone, id}, 25_000}], s}
    end
  end

  defp assist_ally(caster, s, _ctx) do
    adv = adventure()

    case s.assist do
      %{by: by, pos: p} when by != caster ->
        mechanic("assist", "answered")
        {[{:push, caster, p}, {:public_event, :advance, adv["assist_event"], adv["assist_objective"], 1}, {:public_event, :complete, adv["assist_event"], :success}, {:despawn, {:spawned, :pads}}], %{s | assist: nil}}

      _ ->
        {[], s}
    end
  end

  # -- the end ---------------------------------------------------------------------------------------------------------------------------------

  # The Giant Moodie Totem is down.
  defp victory(%{complete: true} = s, _ctx), do: {[], s}

  defp victory(s, _ctx) do
    adv = adventure()
    mcfg = adv["medals"]
    held = Control.held(owners(s), :skeech)
    tiers = Strategy.medal_tiers(mcfg, %{kills: s.kills, deaths: s.deaths, held: held, optionals: s.optionals})
    fails = for obj <- Strategy.failed_carriers(mcfg, tiers), do: {:public_event, :fail, adv["main_event"], obj}
    st = s.strategy

    # "Don't die" succeeds when the Totem falls while it is running ([OC], notes of 2014-06-17)
    # (counted here, once: the advance finishes event 175, and strategy_finished/3 sees it is over)
    survive = if st.running and st.current == "survive", do: [{:public_event, :advance, st.event, st.objective, 1}], else: []
    optionals = if survive == [], do: s.optionals, else: s.optionals + 1
    st = if survive == [], do: st, else: %{st | running: false, current: nil}

    Logger.info("[Dungeon] War of the Wilds: the Giant Moodie Totem fell (#{s.kills} kills, #{s.deaths} deaths, #{held} control points, #{optionals} optionals, medals #{inspect(tiers)})", zone_id: @world)
    mechanic("won", "kills #{s.kills}, deaths #{s.deaths}, held #{held}")
    bars = [{:public_event, :set, adv["main_event"], {adv["objectives"]["moodie_health"], 0}}, {:public_event, :set, adv["main_event"], {adv["objectives"]["destroy"], 100}}]

    {survive ++ fails ++ bars ++ [{:public_event, :complete, adv["main_event"], :success}], %{s | phase: :won, optionals: optionals, strategy: st}}
  end

  # The Giant Skeech Totem is down.
  defp defeat(%{complete: true} = s, _ctx), do: {[], s}

  defp defeat(s, _ctx) do
    adv = adventure()
    Logger.info("[Dungeon] War of the Wilds: the Giant Skeech Totem fell", zone_id: @world)
    mechanic("lost", "the Giant Skeech Totem")
    fails = for {_t, obj} <- adv["medals"]["carriers"], do: {:public_event, :fail, adv["main_event"], obj}
    {fails ++ [{:public_event, :complete, adv["main_event"], :failure}], %{s | phase: :lost}}
  end

  defp finished_main(result, s, ctx) do
    {world, _} = Context.zone(ctx)
    adv = adventure()
    event = BezgelorWorld.Zone.PublicEvents.get(ctx.z).events[adv["main_event"]]
    points = if event, do: BezgelorWorld.PublicEvent.medal_points(event), else: 0
    medal = if event && result == :success, do: BezgelorWorld.PublicEvent.medal_tier(event, 0), else: 0

    for p <- Context.players(ctx) do
      Bezgelor.Events.emit(:instance_completed, %{
        character_id: p.character_id,
        world_id: world,
        difficulty: Encounter.difficulty(ctx),
        duration_s: div(now(ctx) - s.started_at, 1000),
        medal: medal,
        medal_points: points,
        deaths: s.deaths,
        challenges: s.optionals,
        outcome: to_string(result)
      })
    end

    Logger.info(
      "[Dungeon] War of the Wilds finished: #{result}, medal #{medal} (#{points} points), #{s.kills} champion kills, #{s.deaths} deaths",
      zone_id: world
    )

    {all_bars_off() ++
       [{:match, :finish, if(result == :success, do: :success, else: :failure)}, {:cancel_timers}],
     %{s | complete: true}}
  end

  # -- helpers -------------------------------------------------------------------------------------------------------------------------------------

  defp mechanic(name, outcome),
    do: Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "War of the Wilds", mechanic: name, outcome: to_string(outcome)})
end

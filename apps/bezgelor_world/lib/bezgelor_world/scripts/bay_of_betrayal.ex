defmodule BezgelorWorld.Scripts.BayOfBetrayal do
  @moduledoc """
  The Bay of Betrayal (world 3176, an adventure at level 50): a race through Levian Bay against two teams of rival acolytes, with **Technopathy**. Runs once
  per instance. Research and the label of every value: `docs/research/2026-10-13-bay-of-betrayal.md`, `docs/dungeons/bay-of-betrayal.md`; the data is the
  `adventure` block of `bay-of-betrayal.json` (`tools/research/bay.py`).

  ## The run

    1. **The intro** (event 672): kill the mob that attacks Herald Anku'mar, talk to him, hear his 30 s speech. The adventure's own event (673: the trials, the
       race, the medals) runs from the start.
    2. **Trial of Will** (674): the first hallway (bombs, tethers, a sentry, "Opportunity" rods), the Grand Evocator, his speech, three waves of augmented
       Malverine in the den. Then **Team Alpha** appears down the valley for 45 s: engage it and burn the healer first ("Quickly Engage Your Competition", 4629).
    3. **Trial of Cunning** (675): the second hallway to the Star-Comm hall, Varmintron and Gopherzoid (`Canimid`), the battery that floods three of four
       quadrants, and the control of both at once. **Team Beta** waits on the balcony for 45 s once they dig. The tunnel leads to Sublevel Theta.
    4. **Trial of Endurance** (676): Sublevel Theta's thumpers (corridors that hurt until the machines are controlled), the Elder Vault's security room (three
       panels, red floors held by pillars, a grapple), the **Charging Station** (695: Security Sentinels drop Battery Packs that charge the teleporter's panel
       while more come at the group) and the teleporter to Security Hub Sigma. When a rival team is still racing the gauntlet has 240 s ("Stop your Competitors", 4638).
    5. **Calidor Antevian** (`Calidor`): the confrontation, his 38 s speech, the fight. Killing rival teams made him stronger; the group's earlier medals tailored
       the rivals' health and his Fractured Symmetry.

  **Technopathy** (`Technopathy`, pure; `Pulse`): the client's own ability, Spell4 76094, on the event tracker beside "Survive the Trials" (4358) for the
  whole run (the event definition's `abilities`). Pressed at an Eldan Pylon, a battery or a Battery Pack it channels Draining Energies (76096, ten pulses
  of 10 onto the Logic Charge, Hazard 245); at Eldan tech, an augmented creature or the teleporter's panel it channels Communing (76099, ten pulses off
  it). A full charge stuns for 2 s (76100 "Overcharged"), an empty one too (76105 "Exhausted"). None of those units but the
  teleporter's panel has an activate spell, so the client offers no use of them and a press does nothing here; it does offer the grapple, the three panels
  and the charged teleporter (`on_activate/4`).

  **Left behind**: Sublevel Theta, the Elder Vault and Security Hub Sigma are reached only with the group's teleports. Who dies there wakes where that part
  begins (`routes.holocrypts` of the data, `BezgelorWorld.HoloCrypt`), and who enters later is brought there (`on_add_to_map/2`).

  The medal: bronze for completing, silver with a rival team killed and no wipe, gold with both killed and no wipe (the three held objectives 5243-5245).

  GM signals (`/c script signal <name>`): `skip` (finish the running sub-event as a success), `charge` (fill every player), `panels` (disable the three panels),
  `packs_<n>` (deposit n Battery Packs).

  Logging `[Dungeon] Bay of Betrayal`; events `encounter.mechanic` (`event n started`, `team alpha engaged`, `canimids controlled`, `panel A disabled`, ...),
  `instance.completed`.
  """
  use BezgelorWorld.Script, map: 3176

  require Logger

  alias BezgelorProtocol.Packets.World.{ServerHazardAction, ServerHazardList}
  alias BezgelorWorld.Hazard
  alias BezgelorWorld.Script.{Context, Encounter}
  alias BezgelorWorld.Scripts.Expedition
  alias BezgelorWorld.Scripts.BayOfBetrayal.{Corridor, Rivals, Technopathy}
  alias BezgelorData.Instances

  @world 3176
  # Varmintron and Gopherzoid
  @canimids [68_206, 68_207]
  @main 673
  @intro 672
  @will 674
  @cunning 675
  @endurance 676
  @charging 695
  @sigma_phase 6770

  # Someone who enters farther than this from where the group's part of the run begins cannot walk to the group, and is brought there
  # once their client is in the world. It has to reach the far end of the longest part: in the vault the Teleport Pad is 305 m from the
  # start, and who comes back there is with the group. It must stay below 314 m: the nearest places of the canimids' hall lie 314 to 321 m
  # from the vault's start, and no walk leads from there to it. The hall lies 260 m over the vault, so who is much higher or lower
  # than the start is brought too, however near; inside each part the known places lie within 50 m of its start in height.
  @catch_up_m 310.0
  @catch_up_height_m 100.0
  # Looked at twice, as in the Ultimate Protogames: a client that is still loading at the first look stays where it was.
  @catch_up_looks_ms [2_000, 6_000]

  # A canimid that died comes back after this.
  @canimid_back_ms 5_000

  # The Logic Charge (Hazard.tbl).
  @logic_charge 245
  # What Draining Energies is for, and what Communing is for (the client's TargetGroups 12167 and 12168).
  @sources ~w(source room_battery siphon_battery pack)
  # The machines that hold a corridor's strips off for as long as they are controlled.
  @held ~w(thumper pillar)
  @machines ~w(bomb sentry beacon analyzer thumper pillar canimid augmented teleporter)

  @doc "The adventure's data (`adventure` of the instance document)."
  def adventure, do: (Instances.for_world(@world) || %{})["adventure"] || %{}

  defp tcfg, do: adventure()["technopathy"]
  defp obj(key), do: adventure()["objectives"][key]

  # The objectives the script reacts to or drives, by name (`adventure.watch`: the event and the objective of each; the ids are the data's).
  defp watch(key), do: adventure()["watch"][key]["objective"]

  defp watch_key(event, objective),
    do: Enum.find_value(adventure()["watch"], fn {key, w} -> if w["event"] == event and w["objective"] == objective, do: key end)
  defp pos([x, y, z]), do: {x / 1, y / 1, z / 1}
  defp interactable(cid), do: adventure()["interactables"][to_string(cid)]
  defp technopathic(cid), do: tcfg()["units"][to_string(cid)]

  # -- load ------------------------------------------------------------------------------------------------------------------------

  @impl true
  def on_load(ctx) do
    instance = Context.instance(ctx)
    adv = adventure()

    state = %{
      difficulty: (instance && instance[:difficulty]) || 0,
      started_at: now(ctx),
      stage: :intro,
      current: nil,
      tier: nil,
      teams: Rivals.draw(adv["rivals"]),
      team_state: %{alpha: nil, beta: nil},
      killed: 0,
      escaped: 0,
      racing_started: false,
      # the Logic Charge of each player, what their client was last shown of it, and when they were last told something
      meters: %{},
      shown: %{},
      told: %{},
      # what was drained out of a Battery Pack or one of Calidor's batteries, and the pulses a unit has had
      drained: %{},
      stacks: %{},
      controlled: %{},
      sentries: MapSet.new(),
      allies: %{},
      battery: battery_points(adv),
      panel: 0,
      room: false,
      canimid_low: MapSet.new(),
      canimid_ready_until: nil,
      canimid_waiting: %{},
      canimid_done: false,
      will_wave: 0,
      panels: MapSet.new(),
      corridors: MapSet.new(),
      pulses: 0,
      gauntlet: false,
      charged: false,
      teleported: false,
      deaths: 0,
      wipes: 0,
      lost: MapSet.new(),
      complete: false
    }

    Logger.info("[Dungeon] Bay of Betrayal started (difficulty #{state.difficulty}, teams #{inspect(state.teams)}, #{inspect(instance && instance.owner)})", zone_id: @world)
    {[{:public_event, :start, @main}] ++ begin(@intro), %{state | current: @intro}}
  end

  # A player arriving: the group's earlier medals tailor the rivals (the best of the group, [DD]). Nothing leads from the start to Sublevel
  # Theta, the vault or Security Hub Sigma but the group's own teleports, so whoever comes in after one is brought to the group.
  @impl true
  def on_add_to_map(%{type: :player, guid: guid} = player, ctx) do
    s = state(ctx)
    tier = Rivals.tier(best_medal(player))
    new = max(s.tier || 1, tier)
    # (also before the first of those teleports: the group may take it while this client is still loading)
    catch_up = for ms <- @catch_up_looks_ms, do: {:timer, {:catch_up, guid, ms}, ms}

    if new != s.tier,
      do:
        Logger.info(
          "[Dungeon] Bay of Betrayal: the rivals are tailored to tier #{new} (#{player.name})",
          zone_id: @world
        )

    {catch_up, %{s | tier: new}}
  end

  # What is drained cannot be hurt: Draining Energies takes a share of a battery's health with every pulse (SapVital), and what is left in one is counted here.
  # Nor can a thumper or a pillar: the strips beside a thumper hurt whatever stands in them, the group could hurt either,
  # and a broken one could not be controlled any more, so its set burned for good.
  def on_add_to_map(%{type: :creature, creature_id: cid, guid: guid}, _ctx) do
    case technopathic(cid) do
      %{"kind" => kind} when kind in @sources or kind in @held -> [{:set_flags, guid, %{invulnerable: true}}]
      _ -> :ok
    end
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  defp best_medal(%{character_id: id}) when is_integer(id) do
    case Application.get_env(:bezgelor_world, :bay_tier) do
      n when is_integer(n) ->
        n

      _ ->
        try do
          BezgelorDb.PublicEvents.for_character(id, 200)
          |> Enum.filter(&(&1.event_id == @main and &1.result == "success"))
          |> Enum.map(&(&1.tier || 0))
          |> Enum.max(fn -> 0 end)
        rescue
          _ -> 0
        end
    end
  end

  defp best_medal(_player), do: 0

  # Where the part of the run the group is in begins, once no walk leads there from the start. The Holo-Crypts of the parts
  # (`routes.holocrypts` of the instance's data) stand at the same places.
  defp part_start(%{stage: :theta}), do: pos(adventure()["teleports"]["tunnel"])
  defp part_start(%{stage: :vault}), do: pos(adventure()["teleports"]["breach"])

  defp part_start(%{stage: stage}) when stage in [:race, :sigma, :done],
    do: pos(adventure()["teleports"]["panel"])

  defp part_start(_s), do: nil

  # Someone who came in (late, back from a Holo-Crypt, or in again) while the group was elsewhere.
  defp catch_up(guid, s, ctx) do
    with {_, part_y, _} = to <- part_start(s),
         %{position: {_, y, _} = at} <- Context.player(ctx, guid),
         true <- Context.distance(at, to) > @catch_up_m or abs(y - part_y) > @catch_up_height_m do
      Logger.info(
        "[Dungeon] Bay of Betrayal: a late arrival is brought to the group (#{s.stage})",
        zone_id: @world
      )

      [{:push, guid, to, loading_screen: true}]
    else
      _ -> :ok
    end
  end

  # -- events ------------------------------------------------------------------------------------------------------------------------

  # Start a sub-event and tell its script to play its chain.
  defp begin(event_id) do
    Logger.info("[Dungeon] Bay of Betrayal: event #{event_id}", zone_id: @world)
    mechanic("event #{event_id}", "started")
    [{:public_event, :start, event_id}, {:signal, {:public_event, event_id}, :begin, %{variant: 0}}]
  end

  @impl true
  def on_public_event_finish(@intro, :success, ctx), do: next(:will, state(ctx), ctx)
  def on_public_event_finish(@will, :success, ctx), do: next(:cunning, state(ctx), ctx)
  def on_public_event_finish(@cunning, :success, ctx), do: next(:theta, state(ctx), ctx)
  def on_public_event_finish(@endurance, :success, ctx), do: next(:sigma, state(ctx), ctx)
  def on_public_event_finish(@charging, :success, ctx), do: charged(state(ctx), ctx)
  def on_public_event_finish(@main, result, ctx), do: finished_main(result, state(ctx), ctx)
  def on_public_event_finish(_event, _result, _ctx), do: :ok

  # The next part of the run.
  defp next(:will, s, _ctx) do
    mechanic("trial", "will begins")
    {begin(@will), %{s | stage: :will, current: @will, will_wave: 1}}
  end

  defp next(:cunning, s, ctx) do
    actions = [{:public_event, :advance, @main, obj("will"), 1}] ++ begin(@cunning) ++ team_appears(:alpha, s, ctx)
    {actions, %{s | stage: :cunning, current: @cunning, team_state: put_team(s, :alpha, :racing_in)}}
  end

  defp next(:theta, s, _ctx) do
    adv = adventure()
    {team_actions, s} = teams_move_on(s)

    actions =
      [{:public_event, :advance, @main, obj("cunning"), 1}, {:push, :players, pos(adv["teleports"]["tunnel"]), loading_screen: true}, {:cancel_timer, :flood}, {:cancel_timer, :regen}] ++
        team_actions ++ begin(@endurance)

    {actions, %{s | stage: :theta, current: @endurance, room: false}}
  end

  defp next(:sigma, s, ctx) do
    veteran = if Encounter.difficulty(ctx) == "veteran", do: :veteran, else: :normal
    phase = Expedition.phase_actions(@world, @sigma_phase, veteran)
    tier = s.tier || 1
    # Calidor waits (nothing hurts him, he fights nobody) until the confrontation is over
    calidor = {:creature_id, 67_701}

    actions =
      [
        {:public_event, :advance, @main, obj("endurance"), 1},
        {:cancel_timer, :gauntlet},
        {:public_event, :activate, @main, obj("confront")}
      ] ++
        if(s.teleported,
          do: [],
          else: [{:push, :players, pos(adventure()["teleports"]["panel"]), loading_screen: true}]
        ) ++
        phase ++
        [
          {:set_flags, calidor, %{passive: true, invulnerable: true}},
          {:signal, calidor, "tier", %{tier: tier}},
          {:signal, calidor, "stronger", %{teams: s.killed}}
        ] ++ clean_up_gauntlet() ++ [{:timer, :sigma_ready, 500}]

    mechanic("sigma", "tier #{tier}, #{s.killed} team(s) killed")

    Logger.info(
      "[Dungeon] Bay of Betrayal: Security Hub Sigma (tier #{tier}, #{s.killed} team(s) killed)",
      zone_id: @world
    )

    {actions,
     %{
       s
       | stage: :sigma,
         current: nil,
         gauntlet: false,
         teleported: true,
         corridors: MapSet.new()
     }}
  end

  # The Charging Station is done: the panel is charged, the gauntlet ends, and with it the race against the rivals. The client offers the panel's use only while
  # "Kill Your Competition" (4360, 4361) and "Stop your Competitors" (4638) are not active (Creature2 67937, prerequisite 36881), so they are closed here and
  # not by the teleport.
  defp charged(s, _ctx) do
    mechanic("charging station", "charged")
    Logger.info("[Dungeon] Bay of Betrayal: the teleporter's panel is charged", zone_id: @world)

    {[{:cancel_timer, :gauntlet}] ++
       clean_up_gauntlet() ++ race_won(s) ++ Enum.flat_map([:alpha, :beta], &kill_missed(s, &1)),
     %{s | charged: true, gauntlet: false, current: @endurance}}
  end

  defp clean_up_gauntlet,
    do: [
      {:despawn, {:alive, {:creature_id, 67_932}}},
      {:despawn, {:alive, {:creature_id, 67_945}}},
      {:despawn, {:creature_id, 67_933}}
    ]

  # -- objectives ----------------------------------------------------------------------------------------------------------------------

  @impl true
  def on_public_event_objective(event, objective, status, count, ctx) do
    watched(watch_key(event, objective), status, count, state(ctx), ctx)
  end

  # The cunning room opens: the battery floods and the canimids fight.
  defp watched("canimids", :active, 0, s, _ctx) do
    c = adventure()["canimids"]["battery"]
    Logger.info("[Dungeon] Bay of Betrayal: the canimids' room", zone_id: @world)

    {[{:timer, :flood, 12_000}, {:timer, :regen, c["regen_ms"]}],
     %{s | room: true, stage: :canimids}}
  end

  # Sublevel Theta: the thumpers begin.
  defp watched("breach", :active, 0, s, _ctx) do
    ids = for c <- adventure()["corridors"], c["kind"] == "thumpers", do: c["id"]
    {for(id <- ids, do: {:timer, {:corridor, id}, 4_000}), %{s | corridors: MapSet.union(s.corridors, MapSet.new(ids)), stage: :theta}}
  end

  # The end of Theta: the group goes down to the vault; the security room's red floors begin.
  defp watched("breach", :succeeded, _count, s, _ctx) do
    adv = adventure()
    thumpers = for c <- adv["corridors"], c["kind"] == "thumpers", do: c["id"]
    floors = for c <- adv["corridors"], c["kind"] == "red_floor", do: c["id"]
    mechanic("vault", "breached")

    actions =
      for(id <- thumpers, do: {:cancel_timer, {:corridor, id}}) ++
        [{:push, :players, pos(adv["teleports"]["breach"]), loading_screen: true}] ++ for(id <- floors, do: {:timer, {:corridor, id}, 5_000})

    corridors = s.corridors |> MapSet.difference(MapSet.new(thumpers)) |> MapSet.union(MapSet.new(floors))
    {actions, %{s | corridors: corridors, stage: :vault}}
  end

  # The gauntlet begins: sentinels come until the panel is charged; with a rival team racing, 240 s.
  defp watched("charge", :active, 0, s, _ctx) do
    g = adventure()["gauntlet"]
    racing = 2 - s.killed

    race =
      if racing > 0 and not s.racing_started,
        do: [{:public_event, :activate, @main, obj_rivals("race")}],
        else: []

    Logger.info("[Dungeon] Bay of Betrayal: the gauntlet (#{racing} team(s) still racing)", zone_id: @world)
    mechanic("gauntlet", "#{racing} racing")
    {[{:timer, :gauntlet, g["first_ms"]}] ++ race, %{s | gauntlet: true, racing_started: s.racing_started or racing > 0}}
  end

  # "Stop your Competitors" ran out: they reached Calidor first.
  defp watched("race", :failed, _count, s, _ctx) do
    Logger.warning("[Dungeon] Bay of Betrayal: the rivals reached Security Hub Sigma first; the adventure is lost", zone_id: @world)
    mechanic("race", "lost")
    {[{:public_event, :complete, @main, :failure}], %{s | complete: true}}
  end

  # The confrontation: Calidor speaks for 38 s.
  defp watched("confront", :succeeded, _count, s, _ctx) do
    {[{:public_event, :activate, @main, obj("meet")}], s}
  end

  # The speech is over: the fight.
  defp watched("meet", :succeeded, _count, s, _ctx) do
    mechanic("calidor", "released")
    Logger.info("[Dungeon] Bay of Betrayal: Calidor is released", zone_id: @world)
    {[{:set_flags, {:creature_id, 67_701}, %{passive: false, invulnerable: false}}], s}
  end

  defp watched(_key, _status, _count, _s, _ctx), do: :ok

  defp obj_rivals(key), do: adventure()["rivals"]["objectives"][key]

  # -- the units the client offers a use of ---------------------------------------------------------------------------------------------

  # A press of any other unit is not one a client sends: Technopathy is for those (`on_signal(:technopathy, ...)`).
  @impl true
  def on_activate(player, %{creature_id: cid} = unit, _kind, ctx) when is_integer(cid) do
    case interactable(cid) do
      %{"kind" => kind} = cfg -> use_unit(kind, cfg, player, unit, state(ctx), ctx)
      _ -> :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  defp use_unit("grapple", _cfg, player, _unit, s, _ctx) do
    to = pos(adventure()["places"]["panels"]["A"])
    mechanic("grapple", player.name)
    {[{:push, player.guid, to}], s}
  end

  defp use_unit("panel", cfg, player, _unit, s, _ctx) do
    key = cfg["key"]

    if MapSet.member?(s.panels, key) do
      :ok
    else
      panels = MapSet.put(s.panels, key)
      mechanic("panel #{key}", "disabled")
      Logger.info("[Dungeon] Bay of Betrayal: #{player.name} disables the Security Control Panel #{key}", zone_id: @world)
      s = %{s | panels: panels}

      if MapSet.size(panels) >= 3 do
        floors = for c <- adventure()["corridors"], c["kind"] == "red_floor", do: c["id"]

        s = %{
          s
          | corridors: MapSet.difference(s.corridors, MapSet.new(floors)),
            current: @charging
        }

        {[{:despawn, {:creature_id, 68_647}}] ++
           for(id <- floors, do: {:cancel_timer, {:corridor, id}}) ++ begin(@charging), s}
      else
        {[], s}
      end
    end
  end

  defp use_unit("teleporter", _cfg, player, unit, s, _ctx) do
    cond do
      s.charged and not s.teleported ->
        teleport_to_sigma(s)

      s.charged ->
        [whisper(unit, player, "The teleporter is on its way.")]

      true ->
        [
          whisper(
            unit,
            player,
            "Charge the panel with Battery Packs from the Security Sentinels."
          )
        ]
    end
  end

  defp teleport_to_sigma(s) do
    adv = adventure()
    mechanic("teleporter", "activated")

    Logger.info("[Dungeon] Bay of Betrayal: the teleporter to Security Hub Sigma",
      zone_id: @world
    )

    {[
       {:public_event, :advance, @endurance, watch("teleporter"), 1},
       {:push, :players, pos(adv["teleports"]["panel"]), loading_screen: true}
     ], %{s | teleported: true, stage: :race}}
  end

  # The race against the rivals is won when the way to Security Hub Sigma is open.
  defp race_won(%{racing_started: true}),
    do: [{:public_event, :advance, @main, obj_rivals("race"), 1}]

  defp race_won(_s), do: []

  defp whisper(unit, player, text), do: {:whisper, unit.guid, player.guid, text}

  # -- Technopathy ----------------------------------------------------------------------------------------------------------------------

  # A pulse of one of its channels reached a unit (`Pulse`).
  defp technopathy(%{player: guid, spell: spell, unit: unit_guid}, s, ctx) do
    t = tcfg()

    with %{alive?: true} = player <- Context.player(ctx, guid),
         %{alive?: true} = unit <- Context.creature(ctx, unit_guid),
         %{"kind" => kind} = cfg <- technopathic(unit.creature_id) do
      apart = Context.distance(player.position, unit.position)

      cond do
        spell == t["drain"] and kind in @sources ->
          if apart > t["drain_range"] + 3.0,
            do: tell(player, unit, "Move closer to drain it.", s, ctx),
            else: drain(kind, player, unit, s, ctx)

        spell == t["expend"] and kind in @machines ->
          if apart > t["expend_range"] + 3.0,
            do: :ok,
            else: commune(kind, cfg, player, unit, s, ctx)

        true ->
          :ok
      end
    else
      _ -> :ok
    end
  end

  # Draining Energies: the charge goes up by what the source gives.
  defp drain(kind, player, unit, s, ctx) do
    t = tcfg()
    now = now(ctx)
    left = left_in(kind, unit.guid, s, t)
    level = Technopathy.level(s.meters, player.guid, now, t)

    cond do
      left <= 0 ->
        tell(player, unit, "The battery is empty. It charges slowly.", s, ctx)

      # (one of Calidor's batteries is drained by a full player too: it is ours, so that the same few can do it at each of his three casts)
      level >= t["max"] and kind != "siphon_battery" ->
        tell(player, unit, "Your Logic Charge is full.", s, ctx)

      true ->
        {taken, meters} = Technopathy.drain(s.meters, player.guid, left, now, t, kind == "pack")
        {source, s} = taken_from(kind, unit, taken, %{s | meters: meters}, t)
        full = level + taken
        {meter, s} = show(player.guid, full, s)

        if full >= t["max"] and level < t["max"] do
          mechanic("technopathy", "drain #{kind}")

          {source ++ meter ++ [{:apply_aura, player.guid, t["after_drain"]}],
           told(player, s, ctx)}
        else
          {source ++ meter, s}
        end
    end
  end

  # The points left in a source.
  defp left_in("source", _guid, _s, t), do: t["max"]
  defp left_in("room_battery", _guid, s, _t), do: s.battery
  defp left_in(_pack_or_siphon, guid, s, t), do: t["max"] - Map.get(s.drained, guid, 0)

  defp taken_from("source", _unit, _taken, s, _t), do: {[], s}

  defp taken_from("room_battery", _unit, taken, s, _t) do
    left = s.battery - taken

    if left <= 0,
      do: Logger.info("[Dungeon] Bay of Betrayal: the room's battery is drained", zone_id: @world)

    {[], %{s | battery: left}}
  end

  # A Battery Pack or one of Calidor's batteries is used up by one full charge.
  defp taken_from(kind, unit, taken, s, t) do
    out =
      Map.get(s.drained, unit.guid, 0) + if(kind == "siphon_battery", do: t["pulse"], else: taken)

    cond do
      out < t["max"] ->
        {[], %{s | drained: Map.put(s.drained, unit.guid, out)}}

      kind == "pack" ->
        {[{:despawn, unit.guid}], %{s | drained: Map.delete(s.drained, unit.guid)}}

      true ->
        {[{:signal, {:creature_id, 67_701}, "battery_drained", %{guid: unit.guid}}],
         %{s | drained: Map.put(s.drained, unit.guid, out)}}
    end
  end

  # Communing: the charge goes down and the unit obeys.
  defp commune("canimid" = kind, cfg, player, unit, s, ctx) do
    if window_open?(s, ctx),
      do: give(kind, cfg, player, unit, s, ctx),
      else: tell(player, unit, "It does not answer yet.", s, ctx)
  end

  defp commune("teleporter" = kind, cfg, player, unit, s, ctx) do
    cond do
      s.charged -> :ok
      not s.gauntlet -> tell(player, unit, "The panel takes no charge yet.", s, ctx)
      true -> give(kind, cfg, player, unit, s, ctx)
    end
  end

  defp commune(kind, cfg, player, unit, s, ctx), do: give(kind, cfg, player, unit, s, ctx)

  defp give(kind, cfg, player, unit, s, ctx) do
    t = tcfg()

    case Technopathy.give(s.meters, player.guid, now(ctx), t) do
      :empty ->
        tell(player, unit, "Out of Logic Charge: drain an Eldan Pylon or Battery first.", s, ctx)

      {given, packed, meters} ->
        s = %{s | meters: meters}
        level = Technopathy.level(meters, player.guid, now(ctx), t)
        {meter, s} = show(player.guid, level, s)

        {done, s} =
          obey(kind, cfg, Map.put(unit, :by, player), %{given: given, packed: packed}, s, ctx)

        if level <= 0,
          do:
            {meter ++ done ++ [{:apply_aura, player.guid, t["after_expend"]}],
             told(player, s, ctx)},
          else: {meter ++ done, s}
    end
  end

  # A machine is held for as long as what it was given.
  defp obey(kind, _cfg, unit, %{given: given}, s, ctx) when kind in ["thumper", "pillar"],
    do: {[], held(unit.guid, given, s, ctx)}

  # The panel takes the charge of the packs (objective 4440: "using Battery Packs from destroyed Security Sentinels"): a full pack is `pack_value` of its 100.
  defp obey("teleporter", _cfg, unit, %{packed: 0}, s, ctx),
    do: tell(unit.by, unit, "The panel takes only the charge of a Battery Pack.", s, ctx, [])

  defp obey("teleporter", _cfg, _unit, %{packed: packed}, s, _ctx) do
    value = adventure()["gauntlet"]["pack_value"]
    max = tcfg()["max"]
    panel = s.panel + packed
    n = div(panel * value, max) - div(s.panel * value, max)

    {if(n > 0, do: [{:public_event, :advance, @charging, watch("charge"), n}], else: []),
     %{s | panel: panel}}
  end

  # A canimid obeys from its third pulse (Creature2 68206 and 68207 under more than two Charged Particles, prerequisite 36115) and is held like a machine.
  defp obey("canimid", _cfg, unit, %{given: given}, s, ctx) do
    {n, s} = stack(unit.guid, s, ctx)

    if n >= tcfg()["obey_pulses"],
      do: both_controlled(held(unit.guid, given, s, ctx), ctx),
      else: {[], s}
  end

  # The rest does its work once, at the same pulse.
  defp obey(kind, cfg, unit, _given, s, ctx) do
    t = tcfg()
    {n, s} = stack(unit.guid, s, ctx)

    if n == t["obey_pulses"] do
      mechanic("technopathy", kind)

      Logger.debug("[Dungeon] Bay of Betrayal: #{unit.by.name} controls #{cfg["name"]}",
        zone_id: @world
      )

      expend(kind, cfg, unit, Technopathy.lasts_ms(n * t["pulse"], t), s, ctx)
    else
      {[], s}
    end
  end

  defp held(guid, given, s, ctx),
    do: %{
      s
      | controlled:
          Map.put(
            s.controlled,
            guid,
            Technopathy.hold_until(Map.get(s.controlled, guid), given, now(ctx), tcfg())
          )
    }

  # The pulses a unit has had in a row, whoever they came from.
  defp stack(guid, s, ctx) do
    now = now(ctx)

    n =
      case Map.get(s.stacks, guid) do
        {n, at} -> if now - at <= tcfg()["stack_ms"], do: n + 1, else: 1
        nil -> 1
      end

    {n, %{s | stacks: Map.put(s.stacks, guid, {n, now})}}
  end

  # A line for the player, not one with every pulse.
  defp tell(player, unit, text, s, ctx, otherwise \\ :ok) do
    now = now(ctx)
    at = Map.get(s.told, player.guid)

    cond do
      at == nil or now - at > tcfg()["tell_ms"] ->
        {[whisper(unit, player, text)], told(player, s, ctx)}

      otherwise == :ok ->
        :ok

      true ->
        {otherwise, s}
    end
  end

  defp told(player, s, ctx), do: %{s | told: Map.put(s.told, player.guid, now(ctx))}

  # The meter on the player's screen: it appears with the first pulse, moves, and goes when it is empty (with the aura of the charge). The list goes before
  # the action, which the client fails for a hazard it has no entry for.
  defp show(guid, level, s) do
    shown = Map.get(s.shown, guid)

    cond do
      shown == nil and level <= 0 ->
        {[], s}

      shown == level ->
        {[], s}

      level <= 0 ->
        {[
           {:packet, guid, %ServerHazardList{hazards: []}},
           hazard_action(guid, ServerHazardAction.remove()),
           {:remove_aura, guid, tcfg()["aura"]}
         ], %{s | shown: Map.delete(s.shown, guid)}}

      true ->
        appears =
          if shown == nil, do: [hazard_action(guid, ServerHazardAction.enable())], else: []

        timer = if s.shown == %{}, do: [{:timer, :meters, 1_000}], else: []

        {[{:packet, guid, hazard_list(level)}] ++
           appears ++ [hazard_action(guid, ServerHazardAction.updated())] ++ timer,
         %{s | shown: Map.put(s.shown, guid, level)}}
    end
  end

  defp hazard_action(guid, action),
    do: {:packet, guid, %ServerHazardAction{hazard_id: @logic_charge, action: action}}

  # Hazard.tbl row 245, for a server whose extracted client data has no Hazard.json.
  @logic_charge_row %{
    id: @logic_charge,
    hazardTypeEnum: 2,
    meterMaxValue: 100,
    meterThreshold00: 5.0,
    meterThreshold01: 20.0,
    meterThreshold02: 60.0,
    spell4IdThresholdProc00: 0,
    spell4IdThresholdProc01: 0,
    spell4IdThresholdProc02: 0
  }

  defp hazard_list(level) do
    entry = Hazard.entry(@logic_charge) || @logic_charge_row

    # (its thresholds have no spells: they are the marks the client draws)
    threshold =
      Enum.count(
        [entry.meterThreshold00, entry.meterThreshold01, entry.meterThreshold02],
        &(level >= &1)
      )

    %ServerHazardList{
      hazards: [
        ServerHazardList.hazard(
          hazard_id: @logic_charge,
          type: entry.hazardTypeEnum,
          meter: level / 1,
          max: entry.meterMaxValue,
          current_threshold: threshold,
          proc_spell4_id: 0
        )
      ]
    }
  end

  # Once a second while anybody has a charge: it runs out.
  defp meters(s, ctx) do
    t = tcfg()
    now = now(ctx)
    here = MapSet.new(Context.players(ctx), & &1.guid)

    s = %{
      s
      | meters:
          s.meters |> Map.filter(fn {guid, _} -> guid in here end) |> Technopathy.prune(now, t),
        shown: Map.filter(s.shown, fn {guid, _} -> guid in here end)
    }

    {actions, s} =
      Enum.reduce(Map.keys(s.shown), {[], s}, fn guid, {acc, s} ->
        # (never the first meter of the map: `show/3` starts no second timer)
        {more, s} = show(guid, Technopathy.level(s.meters, guid, now, t), s)
        {acc ++ more, s}
      end)

    {actions ++ if(s.shown == %{}, do: [], else: [{:timer, :meters, 1_000}]), s}
  end

  # What a unit does that obeys.
  defp expend("bomb", cfg, unit, _ms, s, _ctx),
    do:
      {[
         {:cast, unit.guid, cfg["spell"], :self},
         {:timer, {:bomb, unit.guid}, cfg["delay_ms"], %{at: unit.position, cfg: cfg}}
       ], s}

  defp expend("sentry", cfg, unit, _ms, s, _ctx) do
    if MapSet.member?(s.sentries, unit.guid) do
      {[], s}
    else
      {[
         {:apply_aura, unit.guid, cfg["aura"]},
         {:timer, {:sentry, unit.guid}, cfg["tick_ms"], %{n: 1, cfg: cfg, at: unit.position}}
       ], %{s | sentries: MapSet.put(s.sentries, unit.guid)}}
    end
  end

  defp expend("beacon", cfg, unit, _ms, s, ctx) do
    holds = for c <- hostiles_near(ctx, unit.position, cfg["radius"]), do: {:hold, c.guid, cfg["hold_ms"]}
    {[{:cast, unit.guid, cfg["spell"], :self}] ++ holds, s}
  end

  defp expend("analyzer", cfg, unit, _ms, s, _ctx),
    do: {[{:timer, {:analyzer, unit.guid}, 100, %{n: 1, cfg: cfg, at: unit.position}}], s}

  # An augmented creature is mind-controlled: it is the group's for as long as the charge lasts (at most `max_ms`) and fights what is hostile round it.
  defp expend("augmented", cfg, unit, ms, s, ctx) do
    c = Context.creature(ctx, unit.guid)

    if c == nil or not c.alive? or Map.has_key?(s.allies, unit.guid) do
      {[], s}
    else
      ticks = max(div(min(ms, cfg["max_ms"]), cfg["tick_ms"]), 1)
      faction = unit.by.faction
      data = %{n: 1, ticks: ticks, cfg: cfg, original: c.faction, faction: faction}
      mechanic("augmented", "controlled")

      {[{:set_faction, unit.guid, faction}, {:evade, unit.guid}, {:timer, {:ally, unit.guid}, cfg["tick_ms"], data}], %{s | allies: Map.put(s.allies, unit.guid, c.faction)}}
    end
  end

  # -- timers -----------------------------------------------------------------------------------------------------------------------

  @impl true
  def on_timer(:meters, _data, ctx), do: meters(state(ctx), ctx)
  def on_timer({:bomb, _guid}, data, ctx), do: bomb(data, state(ctx), ctx)
  def on_timer({:sentry, guid}, data, ctx), do: sentry(guid, data, state(ctx), ctx)
  def on_timer({:analyzer, guid}, data, ctx), do: analyzer(guid, data, state(ctx), ctx)
  def on_timer({:ally, guid}, data, ctx), do: ally(guid, data, state(ctx), ctx)
  def on_timer(:flood, _data, ctx), do: flood(state(ctx), ctx)
  def on_timer(:regen, _data, ctx), do: regen(state(ctx))
  def on_timer({:flood_gone, tag}, _data, _ctx), do: [{:despawn, {:spawned, tag}}]
  def on_timer({:corridor, id}, _data, ctx), do: corridor(id, state(ctx), ctx)
  def on_timer({:strike, tags}, data, ctx), do: strike(tags, data, ctx)
  def on_timer({:strike_gone, tags}, _data, _ctx), do: for(tag <- tags, do: {:despawn, {:spawned, tag}})
  def on_timer(:gauntlet, _data, ctx), do: gauntlet(state(ctx), ctx)
  def on_timer({:wave, n}, _data, ctx), do: wave(n, state(ctx), ctx)
  def on_timer({:window, slot}, _data, ctx), do: window_closed(slot, state(ctx), ctx)
  def on_timer({:poll, slot}, _data, ctx), do: poll(slot, state(ctx), ctx)
  def on_timer({:tailor, slot}, _data, ctx), do: tailor(slot, state(ctx), ctx)
  def on_timer(:canimid_window, _data, ctx), do: canimid_window_closed(state(ctx), ctx)
  def on_timer({:canimid_wait, guid}, _data, ctx), do: canimid_wait(guid, state(ctx), ctx)
  def on_timer(:dig_done, _data, ctx), do: dig_done(state(ctx), ctx)
  def on_timer({:canimid_back, cid}, _data, ctx), do: canimid_back(cid, state(ctx), ctx)
  def on_timer({:catch_up, guid, _ms}, _data, ctx), do: catch_up(guid, state(ctx), ctx)
  def on_timer(:sigma_ready, _data, _ctx), do: :ok
  def on_timer(_name, _data, _ctx), do: :ok

  # An Unstable Node explodes: whoever is within the circle. [QT]: "they will one-shot anybody".
  defp bomb(%{at: at, cfg: cfg}, s, ctx) do
    at = to_tuple(at)
    guid = Enum.find_value(Context.creatures_in_range(ctx, at, 2.0), fn c -> if c.creature_id == 67_602, do: c.guid end)
    hits = hostile_hits(ctx, at, cfg["radius"], cfg["creature_pct"], cfg["boss_pct"])
    people = for p <- Context.players_in_range(ctx, at, cfg["radius"]), do: {:hurt, p.guid, max(trunc(p.max_health * cfg["player_pct"] / 100), 1), nil}
    mechanic("bomb", "exploded")
    {hits ++ people ++ if(guid, do: [{:despawn, guid}], else: []), s}
  end

  # A sentry fights for 25 s.
  defp sentry(guid, %{n: n, cfg: cfg, at: at}, s, ctx) do
    at = to_tuple(at)
    hits = hostile_hits(ctx, at, cfg["range"], cfg["pct"], cfg["boss_pct"])
    ticks = div(cfg["duration_ms"], cfg["tick_ms"])

    if n >= ticks do
      {[], %{s | sentries: MapSet.delete(s.sentries, guid)}}
    else
      {hits ++ [{:timer, {:sentry, guid}, cfg["tick_ms"], %{n: n + 1, cfg: cfg, at: at}}], s}
    end
  end

  # An analyzer exposes whatever stands in its circle.
  defp analyzer(guid, %{n: n, cfg: cfg, at: at}, s, ctx) do
    at = to_tuple(at)
    marks = for c <- hostiles_near(ctx, at, cfg["radius"]), do: {:apply_aura, c.guid, cfg["aura"]}
    ticks = div(cfg["duration_ms"], cfg["tick_ms"])
    again = if n < ticks, do: [{:timer, {:analyzer, guid}, cfg["tick_ms"], %{n: n + 1, cfg: cfg, at: at}}], else: []
    {marks ++ again, s}
  end

  # A controlled creature fights for the group; when the charge is over it is as hostile as it was.
  defp ally(guid, %{n: n, ticks: ticks, cfg: cfg, original: original, faction: faction} = data, s, ctx) do
    c = Context.creature(ctx, guid)
    bosses = adventure()["bosses"] || []

    cond do
      c == nil or not c.alive? ->
        {[], %{s | allies: Map.delete(s.allies, guid)}}

      n > ticks ->
        {[{:set_faction, guid, original}], %{s | allies: Map.delete(s.allies, guid)}}

      true ->
        hits =
          for h <- hostiles_near(ctx, c.position, cfg["range"]), h.guid != guid, h.faction != faction, is_integer(h.max_health) do
            share = if h.creature_id in bosses, do: cfg["boss_pct"], else: cfg["pct"]
            {:hurt, h.guid, max(trunc(h.max_health * share / 100), 1), guid}
          end

        {hits ++ [{:timer, {:ally, guid}, cfg["tick_ms"], %{data | n: n + 1}}], s}
    end
  end

  defp hostile_hits(ctx, at, radius, pct, boss_pct) do
    bosses = adventure()["bosses"] || []

    for c <- hostiles_near(ctx, at, radius), is_integer(c.max_health) do
      share = if c.creature_id in bosses, do: boss_pct, else: pct
      {:hurt, c.guid, max(trunc(c.max_health * share / 100), 1), nil}
    end
  end

  defp hostiles_near(ctx, at, radius) do
    hostile = adventure()["hostile"] || []
    for c <- Context.creatures_in_range(ctx, at, radius), c.alive?, c.creature_id in hostile, do: c
  end

  defp to_tuple({_, _, _} = t), do: t
  defp to_tuple([x, y, z]), do: {x / 1, y / 1, z / 1}

  # -- the canimids' room -------------------------------------------------------------------------------------------------------------

  # The battery floods three of the four quadrants while it holds a charge.
  defp flood(%{room: false}, _ctx), do: :ok

  defp flood(s, _ctx) do
    c = adventure()["canimids"]["battery"]
    again = [{:timer, :flood, c["flood_every_ms"]}]

    if s.battery > 0 do
      spells = Enum.take_random(c["flood_spells"], length(c["flood_spells"]) - c["flood_safe"])
      n = s.pulses + 1
      tag = :"bay_flood_#{n}"

      casts =
        [{:spawn, adventure()["hazard"]["creature"], pos(c["at"]), %{tag: tag, level: 50, faction: adventure()["hazard"]["faction"]}},
         {:set_flags, {:spawned, tag}, %{passive: true, stationary: true, invulnerable: true}},
         {:auto_attack, {:spawned, tag}, false}] ++
          for(spell <- spells, do: {:cast, {:spawned, tag}, spell, {:spawned, tag}}) ++ [{:timer, {:flood_gone, tag}, c["flood_gone_ms"]}]

      mechanic("battery", "flood")
      {casts ++ again, %{s | pulses: n}}
    else
      {again, s}
    end
  end

  # What the room's battery holds, in points of the Logic Charge.
  defp battery_points(adv), do: adv["canimids"]["battery"]["capacity"] * adv["technopathy"]["max"]

  defp regen(%{room: false}), do: :ok

  defp regen(s) do
    c = adventure()["canimids"]["battery"]
    battery = min(s.battery + tcfg()["max"], battery_points(adventure()))
    {[{:timer, :regen, c["regen_ms"]}], %{s | battery: battery}}
  end

  # A pulse of Technopathy (`Pulse`).
  @impl true
  def on_signal(:technopathy, data, ctx), do: technopathy(data, state(ctx), ctx)

  # A canimid is low (a signal from its script).
  def on_signal("canimid_low", data, ctx) do
    s = state(ctx)
    guid = get(data, :guid)
    cc = adventure()["canimids"]
    s = %{s | canimid_low: MapSet.put(s.canimid_low, guid)}

    cond do
      s.canimid_done ->
        {[], s}

      MapSet.size(s.canimid_low) >= 2 ->
        Logger.info("[Dungeon] Bay of Betrayal: both canimids can be controlled", zone_id: @world)
        mechanic("canimids", "ready")

        {[
           {:yell, {:creature_id, 68_206}, cc["ready_text"]},
           {:timer, :canimid_window, cc["window_ms"]},
           {:cancel_timer, {:canimid_wait, guid}}
         ], %{s | canimid_ready_until: now(ctx) + cc["window_ms"]}}

      true ->
        # the other must follow within the susceptible cast, or this one recuperates
        {[{:timer, {:canimid_wait, guid}, cc["window_ms"]}], s}
    end
  end

  # One of them went back to its place. The other may be waiting for it at an eighth of its health, where nothing can hurt it: it recuperates.
  # Once the pair is controlled nothing is taken back: the one that went back digs no more and can be hurt again (`Canimid.on_evade`), the
  # other digs on, and the step ends by its timer.
  def on_signal("canimid_reset", data, ctx) do
    s = state(ctx)
    waiting = MapSet.delete(s.canimid_low, get(data, :guid))

    if s.canimid_done,
      do: :ok,
      else:
        {[{:cancel_timer, :canimid_window}] ++
           for(g <- waiting, do: {:signal, guid_ref(g), "recuperate", %{}}),
         %{
           s
           | canimid_low: MapSet.new(),
             canimid_ready_until: nil,
             controlled: drop_canimids(s.controlled, ctx)
         }}
  end

  def on_signal("skip", _data, ctx), do: skip(state(ctx), ctx)

  def on_signal("charge", _data, ctx) do
    Enum.reduce(Context.players(ctx), {[], state(ctx)}, fn p, {acc, s} ->
      {meter, s} =
        show(p.guid, tcfg()["max"], %{
          s
          | meters: Technopathy.fill(s.meters, p.guid, now(ctx), tcfg())
        })

      {acc ++ meter, s}
    end)
  end

  def on_signal("panels", _data, ctx) do
    Enum.reduce(["A", "B", "C"], {[], state(ctx)}, fn key, {acc, s} ->
      cid =
        Enum.find_value(adventure()["interactables"], fn {id, c} ->
          if c["kind"] == "panel" and c["key"] == key, do: String.to_integer(id)
        end)

      player = List.first(Context.players(ctx))

      case use_unit("panel", %{"key" => key}, player, %{creature_id: cid, guid: 0}, s, ctx) do
        {more, s} -> {acc ++ more, s}
        _ -> {acc, s}
      end
    end)
  end

  def on_signal("packs_" <> n, _data, ctx) do
    {n, _} = Integer.parse(n)

    {[
       {:public_event, :advance, @charging, watch("charge"),
        n * adventure()["gauntlet"]["pack_value"]}
     ], state(ctx)}
  end

  def on_signal("boss_down", _data, _ctx), do: :ok
  def on_signal("boss_engaged", data, _ctx), do: log_boss("engaged", data)
  def on_signal("boss_reset", data, _ctx), do: log_boss("reset", data)
  def on_signal(_name, _data, _ctx), do: :ok

  defp log_boss(what, data) do
    Logger.info("[Dungeon] Bay of Betrayal: #{get(data, :boss)} #{what}", zone_id: @world)
    :ok
  end

  defp get(%{} = data, key), do: data[key] || data[Atom.to_string(key)]
  defp get(_data, _key), do: nil

  defp drop_canimids(controlled, ctx) do
    guids = for id <- @canimids, c <- Context.creatures(ctx, id), do: c.guid
    Map.drop(controlled, guids)
  end

  # (the clock is the zone's monotonic time, which is negative: a unit that was never controlled is not controlled at 0)
  defp controlled?(s, guid, t), do: Map.get(s.controlled, guid, t) > t

  defp window_open?(s, ctx), do: s.canimid_ready_until != nil and s.canimid_ready_until > now(ctx) and not s.canimid_done

  # A canimid that waited alone recuperates.
  defp canimid_wait(guid, s, _ctx) do
    if s.canimid_ready_until == nil and MapSet.member?(s.canimid_low, guid) do
      {[{:signal, guid_ref(guid), "recuperate", %{}}], %{s | canimid_low: MapSet.delete(s.canimid_low, guid)}}
    else
      :ok
    end
  end

  defp guid_ref(guid), do: {:creature, guid}

  # The window closed and the pair was not controlled: both recuperate.
  defp canimid_window_closed(s, ctx) do
    if s.canimid_done do
      :ok
    else
      Logger.info("[Dungeon] Bay of Betrayal: the canimids were not controlled in time; they recuperate", zone_id: @world)
      mechanic("canimids", "recuperate")
      guids = s.canimid_low |> MapSet.to_list()

      {for(g <- guids, do: {:signal, guid_ref(g), "recuperate", %{}}),
       %{s | canimid_low: MapSet.new(), canimid_ready_until: nil, controlled: drop_canimids(s.controlled, ctx)}}
    end
  end

  # Both are controlled at the same time: they dig.
  defp both_controlled(s, ctx) do
    guids = for id <- @canimids, c <- Context.creatures(ctx, id), do: c.guid
    t = now(ctx)

    if length(guids) == 2 and Enum.all?(guids, &controlled?(s, &1, t)) and not s.canimid_done do
      cc = adventure()["canimids"]
      Logger.info("[Dungeon] Bay of Betrayal: Varmintron and Gopherzoid are controlled; they dig", zone_id: @world)
      mechanic("canimids", "controlled")

      actions =
        for(g <- guids, do: {:signal, guid_ref(g), "controlled", %{}}) ++
          [{:cancel_timer, :canimid_window}, {:timer, :dig_done, cc["dig_ms"]}, {:cancel_timer, :flood}, {:cancel_timer, :regen}]

      {actions, %{s | canimid_done: true, room: false}}
    else
      {[], s}
    end
  end

  # One hit can take a canimid from above an eighth of its health to nothing, before it stops being hurt. Only the pair can be controlled, so the one
  # that died comes back to its place, and the other recuperates if it waits.
  defp canimid_death(cid, guid, %{room: true, canimid_done: false} = s) do
    mechanic("canimids", "one died")
    waiting = MapSet.delete(s.canimid_low, guid)

    {[{:cancel_timer, :canimid_window}, {:timer, {:canimid_back, cid}, @canimid_back_ms}] ++
       for(g <- waiting, do: {:signal, guid_ref(g), "recuperate", %{}}),
     %{s | canimid_low: MapSet.new(), canimid_ready_until: nil}}
  end

  defp canimid_death(_cid, _guid, _s), do: :ok

  defp canimid_back(cid, %{room: true, canimid_done: false}, ctx) do
    phases =
      adventure()["events"][to_string(@cunning)]["variants"] |> hd() |> Map.fetch!("phases")

    if Context.creatures(ctx, cid) == [],
      do:
        for(
          phase <- Map.values(phases),
          {:spawn, ^cid, _at, _opts} = back <- Expedition.phase_actions(@world, phase, :veteran),
          do: back
        ),
      else: :ok
  end

  defp canimid_back(_cid, _s, _ctx), do: :ok

  # The hole is dug: the canimids go, the objective is done, Team Beta waits upstairs.
  defp dig_done(s, ctx) do
    {beta, s} = {team_appears(:beta, s, ctx), %{s | team_state: put_team(s, :beta, :racing_in)}}

    {[{:despawn, {:creature_id, 68_206}}, {:despawn, {:creature_id, 68_207}}, {:despawn, {:creature_id, 68_600}}, {:public_event, :advance, @cunning, watch("canimids"), 1}] ++ beta, s}
  end


  # -- the rival teams ------------------------------------------------------------------------------------------------------------

  defp put_team(s, slot, value), do: Map.put(s.team_state, slot, value)

  defp slot_team(s, :alpha), do: Enum.at(s.teams, 0)
  defp slot_team(s, :beta), do: Enum.at(s.teams, 1)

  defp tag_of(slot), do: :"bay_team_#{slot}"

  # A team is on its post: a window opens in which the group can engage it.
  defp team_appears(slot, s, _ctx) do
    r = adventure()["rivals"]
    team = slot_team(s, slot)
    post = pos(r["posts"][Atom.to_string(slot)]["at"])
    members = Rivals.members(r, team)
    n = length(members)
    positions = for i <- 0..(n - 1), do: ring_point(post, 4.0, i, n)
    tag = tag_of(slot)

    spawns =
      for {cid, p} <- Enum.zip(members, positions) do
        {:spawn, cid, [p], %{tag: tag, level: 50, aggro: false}}
      end

    window =
      if slot == :alpha,
        do: [{:public_event, :activate, @main, obj_rivals("window")}],
        else: []

    kill_obj = kill_objective(slot)
    mechanic("team #{slot}", "appears")
    Logger.info("[Dungeon] Bay of Betrayal: team #{team} (#{slot}) waits at its post", zone_id: @world)

    spawns ++ window ++ [{:public_event, :activate, @main, kill_obj}, {:timer, {:tailor, slot}, 1_500}, {:timer, {:poll, slot}, 1_000}, {:timer, {:window, slot}, r["window_ms"]}]
  end

  defp ring_point({x, y, z}, r, i, n) do
    a = 2 * :math.pi() * i / max(n, 1)
    {x + r * :math.cos(a), y, z + r * :math.sin(a)}
  end

  # The tailored health (the group's earlier medals, [DD]).
  defp tailor(slot, s, ctx) do
    tier = s.tier || 1

    if tier > 1 do
      r = adventure()["rivals"]

      for g <- Context.spawned(ctx, tag_of(slot)), c = Context.creature(ctx, g), c != nil, is_integer(c.max_health) do
        {:set_max_health, g, Rivals.health(r, c.max_health, tier)}
      end
    else
      :ok
    end
  end

  # Is the team engaged? Any member in combat counts.
  defp poll(slot, s, ctx) do
    state = Map.get(s.team_state, slot)

    if state == :racing_in do
      members =
        for g <- Context.spawned(ctx, tag_of(slot)), c = Context.creature(ctx, g), c != nil, do: c

      if Enum.any?(members, & &1.in_combat?) do
        engaged(slot, s)
      else
        {[{:timer, {:poll, slot}, 1_000}], s}
      end
    else
      :ok
    end
  end

  defp engaged(slot, s) do
    mechanic("team #{slot}", "engaged")
    Logger.info("[Dungeon] Bay of Betrayal: team #{slot} is engaged in time", zone_id: @world)

    extra =
      if slot == :alpha, do: [{:public_event, :advance, @main, obj_rivals("window"), 1}], else: []

    {extra, %{s | team_state: put_team(s, slot, :engaged)}}
  end

  # The window closed: a team nobody engaged moves on and is still racing.
  defp window_closed(slot, s, _ctx) do
    if Map.get(s.team_state, slot) == :racing_in do
      Logger.info("[Dungeon] Bay of Betrayal: team #{slot} moved on", zone_id: @world)
      mechanic("team #{slot}", "moved on")
      s = %{s | team_state: put_team(s, slot, :escaped), escaped: s.escaped + 1}
      {lost, s} = lose_medals(s)

      {[{:despawn, {:alive, {:spawned, tag_of(slot)}}}, {:cancel_timer, {:poll, slot}}] ++
         kill_missed(s, slot) ++ lost, s}
    else
      :ok
    end
  end

  # "Kill Your Competition" (4360, 4361) of a team that is not dead and will not be seen again is over: missed, which does not lose the run (`may_fail`).
  defp kill_missed(s, slot) do
    if Map.get(s.team_state, slot) in [nil, :dead],
      do: [],
      else: [{:public_event, :fail, @main, kill_objective(slot)}]
  end

  defp kill_objective(:alpha), do: obj_rivals("kill_alpha")
  defp kill_objective(:beta), do: obj_rivals("kill_beta")

  # A team is gone after the room it was in: whatever is left of it moves on.
  defp teams_move_on(s) do
    s =
      Enum.reduce([:alpha, :beta], s, fn slot, s ->
        if Map.get(s.team_state, slot) == :engaged,
          do: %{s | team_state: put_team(s, slot, :gone)},
          else: s
      end)

    {for(slot <- [:alpha, :beta], do: {:despawn, {:alive, {:spawned, tag_of(slot)}}}), s}
  end

  # The medals the run can no longer earn (once each).
  defp lose_medals(s, final? \\ false) do
    carriers = adventure()["medals"]["carriers"]

    lost = Rivals.lost_medals(%{killed: s.killed, escaped: s.escaped, wipes: s.wipes}, final?)
    new = Enum.reject(lost, &MapSet.member?(s.lost, &1))
    actions = for medal <- new, do: {:public_event, :fail, @main, carriers[Atom.to_string(medal)]}
    {actions, %{s | lost: Enum.reduce(new, s.lost, &MapSet.put(&2, &1))}}
  end

  # -- the gauntlet and the waves ------------------------------------------------------------------------------------------------------

  defp gauntlet(%{gauntlet: false}, _ctx), do: :ok

  defp gauntlet(s, ctx) do
    g = adventure()["gauntlet"]

    alive =
      length(Context.creatures(ctx, g["sentinel"])) + length(Context.creatures(ctx, g["stalker"]))

    again = [{:timer, :gauntlet, g["every_ms"]}]

    if alive >= g["cap"] do
      {again, s}
    else
      spots = g["spots"]
      n = s.pulses

      sentinels = for i <- 0..(g["sentinels"] - 1), do: {:spawn, g["sentinel"], [pos(Enum.at(spots, rem(n + i, length(spots))))], %{tag: :gauntlet, level: 50, aggro: true}}
      stalkers = for i <- 0..(g["stalkers"] - 1), do: {:spawn, g["stalker"], [pos(Enum.at(spots, rem(n + i + 2, length(spots))))], %{tag: :gauntlet, level: 50, aggro: true}}
      {sentinels ++ stalkers ++ again, %{s | pulses: n + 1}}
    end
  end

  # Waves 2 and 3 of the Trial of Will (the first comes with the chain's step).
  defp wave(n, s, _ctx) do
    w = adventure()["waves"]
    list = Enum.at(w["list"], n - 1)

    if list == nil or s.stage != :will do
      :ok
    else
      center = pos(w["at"])

      units =
        for %{"creature" => cid, "count" => count} <- list, do: {cid, count}

      total = Enum.reduce(units, 0, fn {_cid, count}, acc -> acc + count end)

      {spawns, _} =
        Enum.reduce(units, {[], 0}, fn {cid, count}, {acc, k} ->
          positions = for i <- 0..(count - 1), do: ring_point(center, w["radius"], k + i, total)
          {acc ++ [{:spawn, cid, positions, %{tag: :will_wave, level: 50, aggro: true}}], k + count}
        end)

      Logger.info("[Dungeon] Bay of Betrayal: wave #{n} of the Trial of Will", zone_id: @world)
      mechanic("wave #{n}", "started")
      {spawns, %{s | will_wave: n}}
    end
  end

  # -- corridors --------------------------------------------------------------------------------------------------------------------

  defp corridor(id, s, ctx) do
    if MapSet.member?(s.corridors, id) do
      c = Enum.find(adventure()["corridors"], &(&1["id"] == id))
      units = Context.creatures(ctx, c["control"]["creature"])
      again = [{:timer, {:corridor, id}, c["every_ms"]}]

      if Corridor.held?(c, units, s.controlled, now(ctx)) do
        {again, s}
      else
        n = s.pulses + 1
        tags = for {_p, i} <- Enum.with_index(c["points"]), do: :"bay_c_#{n}_#{i}"
        h = adventure()["hazard"]

        pulses =
          Enum.zip(c["points"], tags)
          |> Enum.flat_map(fn {p, tag} ->
            [
              {:spawn, h["creature"], pos(p), %{tag: tag, level: h["level"], faction: h["faction"]}},
              {:set_flags, {:spawned, tag}, %{passive: true, stationary: true, invulnerable: true}},
              {:auto_attack, {:spawned, tag}, false},
              {:cast, {:spawned, tag}, c["warn"], {:spawned, tag}}
            ]
          end)

        {pulses ++
           again ++
           [{:timer, {:strike, tags}, c["warn_ms"], %{spell: c["spell"], gone_ms: c["gone_ms"]}}],
         %{s | pulses: n}}
      end
    else
      :ok
    end
  end

  defp strike(tags, %{spell: spell, gone_ms: gone}, _ctx) do
    for(tag <- tags, do: {:cast, {:spawned, tag}, spell, {:spawned, tag}}) ++
      [{:timer, {:strike_gone, tags}, gone}]
  end

  # -- deaths -------------------------------------------------------------------------------------------------------------------------

  @impl true
  def on_unit_death(%{type: :player, guid: guid}, _killer, ctx) do
    s = state(ctx)
    others = Enum.filter(Context.players(ctx), &(&1.guid != guid and &1.alive?))
    wipe? = others == []

    s = %{
      s
      | deaths: s.deaths + 1,
        wipes: if(wipe?, do: s.wipes + 1, else: s.wipes),
        meters: Map.delete(s.meters, guid)
    }

    {meter, s} = show(guid, 0, s)

    if wipe?,
      do:
        Logger.warning("[Dungeon] Bay of Betrayal: the group wiped (#{s.wipes})", zone_id: @world)

    {lost, s} = if wipe?, do: lose_medals(s), else: {[], s}
    {meter ++ lost, s}
  end

  def on_unit_death(%{type: :creature, creature_id: cid, guid: guid}, _killer, ctx) do
    s = state(ctx)

    cond do
      cid == 67_701 -> win(s, ctx)
      cid in wave_ids() -> wave_death(guid, s, ctx)
      cid in @canimids -> canimid_death(cid, guid, s)
      true -> rival_death(cid, guid, s, ctx)
    end
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  defp wave_ids, do: for(list <- adventure()["waves"]["list"], %{"creature" => c} <- list, uniq: true, do: c)

  # A wave of the Trial of Will is cleared when no creature of the waves is left.
  defp wave_death(dying, s, ctx) do
    if s.stage == :will and s.will_wave in 1..3 do
      left = for id <- wave_ids(), c <- Context.creatures(ctx, id), c.guid != dying, c.alive?, do: c

      if left == [] do
        w = adventure()["waves"]
        Logger.info("[Dungeon] Bay of Betrayal: wave #{s.will_wave} of the Trial of Will is cleared", zone_id: @world)
        mechanic("wave #{s.will_wave}", "cleared")
        more = if s.will_wave < 3, do: [{:timer, {:wave, s.will_wave + 1}, w["delay_ms"]}], else: []
        {[{:public_event, :advance, @will, w["objective"], 1}] ++ more, s}
      else
        :ok
      end
    else
      :ok
    end
  end

  # A rival fell: a team is killed when all five are.
  defp rival_death(cid, dying, s, ctx) do
    r = adventure()["rivals"]

    slot =
      Enum.find([:alpha, :beta], fn slot ->
        team = slot_team(s, slot)
        team != nil and cid in Rivals.members(r, team) and dying in Context.spawned(ctx, tag_of(slot))
      end)

    case slot do
      nil ->
        :ok

      slot ->
        kill_obj = kill_objective(slot)
        left = for g <- Context.spawned(ctx, tag_of(slot)), g != dying, c = Context.creature(ctx, g), c != nil, c.alive?, do: g
        advance = {:public_event, :advance, @main, kill_obj, 1}

        if left == [] and Map.get(s.team_state, slot) in [:racing_in, :engaged] do
          mechanic("team #{slot}", "killed")
          Logger.info("[Dungeon] Bay of Betrayal: team #{slot} is dead (#{s.killed + 1} killed)", zone_id: @world)
          s = %{s | killed: s.killed + 1, team_state: put_team(s, slot, :dead)}
          {[advance, {:cancel_timer, {:poll, slot}}, {:cancel_timer, {:window, slot}}], s}
        else
          {[advance], s}
        end
    end
  end

  # -- the end ------------------------------------------------------------------------------------------------------------------------

  defp win(s, ctx) do
    Logger.info("[Dungeon] Bay of Betrayal: Calidor Antevian is down after #{div(now(ctx) - s.started_at, 1000)} s (#{s.killed} team(s) killed, #{s.wipes} wipe(s))", zone_id: @world)
    mechanic("calidor", "defeated")
    {lost, s} = lose_medals(s, true)
    exit = adventure()["exit"]
    {x, y, z} = pos(exit["at"])

    actions =
      lost ++
        [
          {:public_event, :advance, @main, obj("kill"), 1},
          {:public_event, :advance, @main, obj("survive"), 1},
          {:public_event, :complete, @main, :success},
          {:spawn, exit["creature_id"], {x, y, z}, %{tag: :exit, entity_type: exit["entity_type"], display_info: exit["display_info"], faction: exit["faction"]}}
        ]

    {actions, %{s | complete: true, stage: :done}}
  end

  defp finished_main(result, s, ctx) do
    {world, _} = Context.zone(ctx)
    event = BezgelorWorld.Zone.PublicEvents.get(ctx.z).events[@main]
    points = if event, do: BezgelorWorld.PublicEvent.medal_points(event), else: 0
    medal = if event && result == :success, do: BezgelorWorld.PublicEvent.medal_tier(event, 0), else: 0

    for p <- Context.players(ctx) do
      Bezgelor.Events.emit(:instance_completed, %{
        character_id: p.character_id,
        world_id: world,
        difficulty: Encounter.difficulty(ctx) |> difficulty_number(),
        duration_s: div(now(ctx) - s.started_at, 1000),
        medal: medal,
        medal_points: points,
        deaths: s.deaths,
        challenges: 0,
        outcome: to_string(result)
      })
    end

    Logger.info("[Dungeon] Bay of Betrayal finished: #{result}, medal #{medal} (#{points} points), #{s.deaths} deaths", zone_id: world)
    {[{:match, :finish, if(result == :success, do: :success, else: :failure)}, {:cancel_timers}], %{s | complete: true}}
  end

  defp difficulty_number("veteran"), do: 1
  defp difficulty_number(_), do: 0

  # GM: finish the running sub-event as a success.
  defp skip(%{current: event} = s, _ctx) when is_integer(event), do: {[{:public_event, :complete, event, :success}], s}
  defp skip(_s, _ctx), do: :ok

  defp mechanic(mechanic, outcome),
    do: Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "Bay of Betrayal", mechanic: mechanic, outcome: to_string(outcome)})
end

defmodule BezgelorWorld.Scripts.OpeningDoors do
  @moduledoc """
  Opening Doors in Exo-Lab Prime for Exiles (8869) and Dominion (8870).

  The client's Genesis Prime event (444) supplies the chamber, Drusera, datacube,
  return and escape objectives. Retail footage shows the quest still pending after
  the Genesis Chamber conversation and datacube, and achieved after the rescue
  at the lab's exit (Bog Otter, "WildStar World Story - Ep 1 - Opening Doors",
  17:18 to 20:22, E7QR8vuJqHA). The escape marker, WorldLocation2 38712, is also
  where this instance starts. It must not count until the player comes back from
  the chamber. The Genesis Mainframe opens the elemental rooms. Recovering
  the primal charges and reading the Primal Lab datacube unlock the pad.

  Each quest holder gets their own instance of the event tracker. The active
  retail TalkTo row gives the client its Drusera prompt. Players share a fight,
  but conversations, consoles, datacubes and escape credit are individual.
  """
  use BezgelorWorld.Script, map: 2173, kind: :instanced_map

  alias BezgelorData.{PublicEvents, Store}

  alias BezgelorProtocol.Packets.World.{
    ServerPublicEventObjectiveStatusUpdate,
    ServerStoryTextUnit,
    ServerUnitInUse
  }

  alias BezgelorWorld.Cinematic.{OpeningDoorsGenesis, OpeningDoorsRescue}
  alias BezgelorWorld.Lore.Datacubes
  alias BezgelorWorld.Progress.PlayerCache

  alias BezgelorWorld.Scripts.OpeningDoors.{
    Contest,
    Controls,
    Elements,
    Epilogue,
    FireWarnings,
    Hazards,
    Lines,
    Scenes
  }

  alias BezgelorWorld.{Progress, PublicEvent, Teleporters}
  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Script.Context

  @quest_by_faction %{166 => 8870, 167 => 8869}
  @faction_quests Map.to_list(@quest_by_faction)
  @discover_by_quest %{8870 => 15_939, 8869 => 15_936}
  @discover_objectives Map.values(@discover_by_quest)
  @world 2173
  @event 444
  @investigate 1769
  @meet 1768
  @core 1740
  @modules 1741
  @security 1743
  @personnel 1742
  @command 1744
  @lab_cube 1745
  @briefing 2471
  @mainframe 1747
  @earth_fire 1777
  @earth 1748
  @fire 1802
  @water_air 1778
  @holdout 1749
  @life 1750
  @life_boss 1751
  @logic 1752
  @logic_boss 1753
  @primal_cube 1754
  @enter 1755
  @speak 1756
  @cube 1757
  @return 1759
  @escape 1770
  @sequence [
    [@investigate],
    [@meet],
    [@core],
    [@modules],
    [@security],
    [@personnel],
    [@command],
    [@lab_cube],
    [@briefing],
    [@mainframe],
    [@earth_fire, @water_air],
    [@earth, @fire, @holdout],
    [@life],
    [@life_boss],
    [@logic],
    [@logic_boss],
    [@primal_cube],
    [@enter],
    [@speak],
    [@cube],
    [@return],
    [@escape]
  ]
  @objectives List.flatten(@sequence)

  @meeting 38_772
  @appearance_range 15.0
  @arena 38_965
  @arena_radius 70.0
  # Core Control pod props 5338 and 5340, at the floor rather than the model origin.
  @west {-29.537, -151.831, -217.150}
  @east {30.196, -151.831, -217.150}
  @earth_room 39_015
  @water_room 39_018
  @room_radius 38.0
  # The mainframe and the central aisle are inside the bosses' 70 m leash.
  @boss_radius 60.0
  # The client lets the player start a cast at the edge of a prop. Allow
  # for its raised origin and the player's last movement update at cast end.
  @elemental_reach 8.0
  # The transfer starts at 16:29 and completes at 19:04 in MSWLPg2AsX8.
  @holdout_ms 155_000
  @control 38_773
  @guide_speed 10.0
  # Left of a player who stands at the mainframe, on its step (LovOx8tUx18, 4:59).
  @beside_mainframe {-3.8, -147.41, -95.5}
  # How long after a console what it brings on waits for what is said first (LovOx8tUx18): the Avatar and Drusera
  # take each other on and the first construct comes (0:51 to 1:12), the Command Construct comes (3:23 to 3:42).
  @hush %{
    @core => [contest: 12_000, constructs: 20_000],
    @personnel => [command: 19_000]
  }
  @hushes [:contest, :constructs, :command]
  # How long after a console, or the talk in the chamber, the tracker names the next step (LovOx8tUx18, read at half a
  # second: 0:51, 3:08, 3:25, 5:15, 7:42, 10:29, 11:15 and 12:55). Everything else moves it on at once.
  @named_ms %{
    @core => 15_000,
    @security => 4_000,
    @personnel => 14_000,
    @earth_fire => 3_500,
    @water_air => 2_000,
    @life => 5_000,
    @logic => 4_500,
    @speak => 12_000
  }
  # What leaves the tracker at once all the same: the other transfer's step, and the talk.
  @unnamed %{@earth_fire => @water_air, @water_air => @earth_fire, @speak => @speak}
  @cued [@security, @personnel, @earth_fire, @water_air, @speak, @escape]
  @avatar_place 38_796
  @security_guide 38_782
  @personnel_guide 38_783
  @lab_pad 38_959
  @chamber_pad 38_984
  @exit 38_712
  @drusera 48_318
  # The same figure under the name "Mysterious Apparition".
  @apparition 50_421
  @below 20.0
  @avatar 48_320
  @cubes [
    {@lab_cube, 48_443, 48_444, 573},
    {@primal_cube, 48_445, 48_446, 574},
    {@cube, 48_447, 48_448, 575}
  ]
  @check_ms 250
  @cinematic_grace_ms 15_000
  # The client shows a creature about 3.3 s after it is sent: the Drusera to talk to is sent that long before the
  # scene of the chamber ends, so that she is not in its picture and stands there after it.
  @birth_ms 3_000
  @talk_range 6.0
  @cube_range 6.0
  # A cube the character has read already: anywhere in its room. The second one's step opens with
  # the last elemental boss, whose fight counts up to 68 m from it, and the pad it lights is 111 m away.
  @known_cube_range 115.0
  @known_cube_height 15.0

  @definition %{
    sequence: @sequence,
    # The player chooses which transfer comes first (`transfers/2`).
    script_activates: [@earth_fire, @water_air],
    locations: %{
      @investigate => @meeting,
      @meet => @meeting,
      @core => 38_983,
      @modules => @arena,
      @security => 38_968,
      @personnel => 38_967,
      @command => @arena,
      @lab_cube => 38_969,
      @briefing => @control,
      @mainframe => 39_022,
      @earth_fire => 39_014,
      @earth => @earth_room,
      @fire => @earth_room,
      @water_air => 39_017,
      @holdout => @water_room,
      @life => 39_162,
      @life_boss => 39_772,
      @logic => 39_161,
      @logic_boss => 39_771,
      @primal_cube => 39_024,
      @enter => @lab_pad,
      @speak => 39_028,
      @cube => 39_027,
      @return => @chamber_pad,
      @escape => @exit
    }
  }

  # 39018 is the room center, but its client radius is 216,483 m. Keep it for
  # the 38 m server check and point the map at the same console as step 1778.
  @event_definition put_in(@definition, [:locations, @holdout], @definition.locations[@water_air])

  # Keep the location fallback when the client event data needed by the script is unavailable.
  def scripted_objective?(id) when id in @discover_objectives,
    do: event_template() != nil

  def scripted_objective?(_id), do: false

  # Teleporter 48309 uses prerequisite 20035. A player who comes back
  # before the chamber dialogue or datacube must still be able to return.
  def chamber_open?(%PublicEvent{} = event) do
    Enum.any?([@enter, @speak, @cube, @return], &active?(event, &1))
  end

  # Visitors without an event can still use the pad to collect lore.
  def chamber_open?(nil), do: true
  def chamber_open?(_), do: false

  def escaping?(nil), do: false
  def escaping?(run), do: active?(event_of(run), @escape)

  @impl true
  def on_load(_ctx), do: {[], %{}}

  @impl true
  def on_add_to_map(%{type: :player} = player, ctx) do
    case arrive(player, ctx) do
      :ok -> on_pod(player)
      {actions, runs} -> {on_pod(player) ++ actions, runs}
      actions -> on_pod(player) ++ actions
    end
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  # Every way into a part of the lab ends on a teleporter's pod, and each is a change of world for the client, so the
  # pad's own arrival (`Zone.TeleporterHooks.landed/3`) has nobody to play on: its effect is played here
  # (https://www.youtube.com/watch?v=E7QR8vuJqHA&t=184s and &t=1141s).
  defp on_pod(%{guid: guid, position: position}) do
    if Enum.any?([@exit, @lab_pad, @chamber_pad], &near_marker?(position, &1, 1.0)),
      do: [{:apply_aura, guid, Teleporters.arrive_spell()}],
      else: []
  end

  defp arrive(%{guid: guid} = player, ctx) do
    case state(ctx)[guid] do
      %PublicEvent{} = event ->
        if quest_active?(ctx, guid) do
          # A teleport or a reconnect reloads the client in the same running instance.
          packet =
            PublicEvent.start_packet(event, PublicEvent.team_of(event, guid), Context.now(ctx))

          avatar = if needs_avatar?(event), do: engage_avatar(ctx), else: []

          [
            {:cancel_timer, {:forget, guid}},
            {:packet, guid, packet},
            {:timer, :check, @check_ms} | avatar
          ] ++ replay(ctx, guid, event)
        else
          {cleanup(guid), forget(state(ctx), guid)}
        end

      _ ->
        start(player, ctx)
    end
  end

  @impl true
  def on_objective_update(%{faction: faction} = player, quest, 1, _count, ctx)
      when {faction, quest} in @faction_quests,
      do: start(player, ctx)

  def on_objective_update(_player, _quest, _index, _count, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, guid: guid} = player, ctx) do
    runs = state(ctx)

    case runs[guid] do
      nil ->
        close_empty_lab(ctx, runs, guid)

      run ->
        # Reconnect at the saved position with the same objectives. Interrupted
        # survival timers and rescues must start again with a live participant.
        if player.same_instance? or player.logout? do
          expiry =
            if player.logout?,
              do: [{:timer, {:forget, guid}, BezgelorWorld.Instances.Rules.relog_grace_ms()}],
              else: []

          end_visit(Map.put(runs, guid, event_of(run)), guid, expiry ++ stop_encounters(guid))
        else
          runs = forget(runs, guid)
          end_visit(runs, guid, cleanup(guid) ++ close_empty_lab(ctx, runs, guid))
        end
    end
  end

  def on_remove_from_map(_entity, _ctx), do: :ok

  # An empty micro instance can be reused before it unloads. Keep both doors
  # open for anyone still inside, including a pending reconnect.
  defp close_empty_lab(ctx, runs, leaving) do
    if Enum.any?(Map.keys(runs), &is_integer/1) or
         Enum.any?(Context.players(ctx), &(&1.guid != leaving)),
       do: [],
       else: doors(:close)
  end

  defp doors(action), do: for(id <- [48_974, 48_973], do: {:door, {:creature_id, id}, action})

  @impl true
  def on_quest_state_change(%{guid: guid, faction: faction}, quest, new, _old, ctx)
      when {faction, quest} in @faction_quests and new != 1 do
    case Map.pop(state(ctx), guid) do
      {nil, _} ->
        :ok

      {run, runs} ->
        {_event, out} = PublicEvent.leave(event_of(run), guid, :left_area)
        end_visit(forget(runs, guid), guid, cleanup(guid) ++ packets(out, guid))
    end
  end

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  defp stop_encounters(guid) do
    [
      {:cancel_timer, {:chamber_guide, guid}},
      {:cancel_timer, {:rescue_scene, guid}},
      {:cancel_timer, {:evacuate, guid}},
      {:cancel_timer, {:holdout, guid}},
      {:cancel_timer, {:transfer, guid}},
      {:cancel_timer, {:tracker, guid}}
    ] ++
      for(what <- @hushes, do: {:cancel_timer, {:hush, what, guid}}) ++
      Hazards.stop(guid) ++
      Elements.stop(guid) ++ Controls.stop(guid) ++ Scenes.stop(guid) ++ Epilogue.stop(guid)
  end

  defp cleanup(guid),
    do:
      [
        remove_guide(guid),
        remove_apparition(guid),
        {:cancel_timer, {:forget, guid}},
        {:cancel_timer, {:guide_cast, guid}} | stop_encounters(guid)
      ] ++ Controls.restore(guid) ++ Epilogue.clear(guid) ++ chamber_visibility(guid, :show_to)

  defp forget(runs, guid) do
    runs |> Map.delete(guid) |> Map.update(:spent, %{}, &Map.delete(&1, guid))
  end

  defp replay(ctx, guid, event) do
    spent = get_in(state(ctx), [:spent, guid]) || %{}

    pods =
      for {id, room} <- [{@earth, :earth}, {@fire, :fire}], active?(event, id), reduce: [] do
        actions ->
          used =
            case Context.creature(ctx, spent[id]) do
              %{position: pos} -> Elements.spent(guid, room, pos)
              _ -> []
            end

          actions ++ Elements.start(guid, room) ++ used
      end

    chamber =
      cond do
        active?(event, @enter) ->
          chamber_visibility(guid, :hide_from)

        active?(event, @speak) ->
          chamber_visibility(guid, :hide_from) ++ Elements.start(guid, :chamber)

        active?(event, @cube) ->
          Elements.start(guid, :chamber)

        active?(event, @return) ->
          hide = for unit <- chamber_drusera(ctx), do: {:hide_from, guid, unit}
          hide ++ Epilogue.wait(guid) ++ Elements.start(guid, :chamber)

        active?(event, @escape) ->
          Epilogue.stand(ctx, guid, &marker/1, marker(@lab_pad))

        true ->
          []
      end

    # The scene that gives her name ended with the visit.
    named =
      cond do
        Context.spawned(ctx, {:apparition, guid}) == [] -> []
        Context.spawned(ctx, {:guide, guid}) == [] -> wait_below(guid) ++ name_her(guid)
        true -> name_her(guid)
      end

    Controls.replay(guid, event, spent) ++ pods ++ chamber ++ named
  end

  defp chamber_visibility(guid, action),
    do: [{action, guid, {:creature_id, @drusera}} | chamber_cube(guid, action)]

  defp chamber_cube(guid, action),
    do: for(id <- [48_447, 48_448], do: {action, guid, {:creature_id, id}})

  defp end_visit(runs, guid, actions) do
    {token, contests} = Map.pop(Map.get(runs, :contests, %{}), guid)
    {warnings, fires} = FireWarnings.leave(Map.get(runs, :fires, %{}), guid)
    # A same-instance reload can finish before the next room check. Forget
    # the cancelled clock now so that re-entry starts a full holdout.
    {previous, _} = holdout = Map.get(runs, :holdout, {MapSet.new(), Hazards.initial_pressure()})
    {stop, runs} = holdout(Map.delete(runs, :holdout), MapSet.delete(previous, guid), holdout)

    runs =
      runs
      |> Map.put(:contests, contests)
      |> Map.put(:fires, fires)
      |> Map.update(:cues, %{}, &Map.delete(&1, guid))
      |> Map.update(:hush, %{}, &Map.delete(&1, guid))
      |> Map.update(:held, %{}, &Map.delete(&1, guid))
      |> Map.update(:looks, %{}, &Map.delete(&1, guid))

    {warnings ++ Contest.stop(guid, token) ++ stop ++ actions, runs}
  end

  defp start(%{guid: guid} = player, ctx) do
    runs = state(ctx)

    with %{kind: :micro} <- Context.instance(ctx),
         false <- Map.has_key?(runs, guid),
         true <- quest_active?(ctx, guid),
         %{} = template <- event_template() do
      {event, _} = PublicEvent.new(template, @event_definition, Context.now(ctx))
      participant = %{player | class: player.class || 0, path: player.path || 0}
      {event, out} = PublicEvent.join(%{event | reward_type: 0}, participant, Context.now(ctx))
      intro = [{:talking_head, guid, 6593}, {:timer, :check, @check_ms}]
      {packets(out, guid) ++ intro, Map.put(runs, guid, event)}
    else
      _ -> :ok
    end
  end

  @impl true
  def on_activate(%{guid: guid, alive?: true} = player, %{creature_id: id} = unit, kind, ctx) do
    cube =
      Enum.find(@cubes, fn {_, known, fresh, _} ->
        {id, kind} in [{known, :plain}, {fresh, :activate}]
      end)

    # Both factions share the map. The fresh model owns the activation spell,
    # the known one owns the lore. Only event credit requires the faction's quest.
    if cube && near_unit?(player, unit, @cube_range) do
      {objective, known, fresh, _} = cube
      if id == fresh, do: Progress.publish(player.character_id, {:activate, known, 0, :plain})
      read_cube(ctx, guid, objective)
    else
      use_control(ctx, player, unit, id, kind)
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  defp use_control(ctx, %{guid: guid} = player, unit, id, kind) do
    runs = state(ctx)

    with %PublicEvent{} = event <- runs[guid],
         true <- quest_active?(ctx, guid),
         false <- Controls.blocked?(runs, guid, id, unit.guid) do
      terminal = Controls.terminal(id)
      pod = Controls.decanter(id)
      range = if pod || terminal in [@earth_fire, @water_air], do: @elemental_reach, else: 5.0

      cond do
        kind == :interact and id == @drusera and near_unit?(player, unit, @talk_range) ->
          talk(ctx, guid, event, unit)

        kind != :activate or not near_unit?(player, unit, range) ->
          :ok

        terminal != nil and active?(event, terminal) ->
          avatar = if terminal == @core, do: engage_avatar(ctx), else: []

          actions =
            avatar ++ Controls.hide(guid, terminal) ++ console_actions(ctx, guid, terminal)

          {out, runs} = advance(ctx, guid, event, terminal, actions)
          looks = if terminal == @personnel, do: [], else: looks(ctx, guid, runs[guid])
          hushes = Map.get(@hush, terminal, [])
          timers = for {what, ms} <- hushes, do: {:timer, {:hush, what, guid}, ms}
          {out ++ looks ++ timers, hush(runs, guid, Keyword.keys(hushes))}

        pod != nil ->
          release_pair(runs, event, pod, unit)

        true ->
          :ok
      end
    else
      _ -> :ok
    end
  end

  # Release the pair just in front of this decanter, on the room floor.
  defp release_pair(runs, event, objective, unit) do
    ids =
      case {objective, event.objectives[objective].count} do
        {@earth, 0} -> [48_086, 48_086]
        {@earth, _} -> [48_086, 48_268]
        {@fire, _} -> [48_059, 48_271]
      end

    {x, _, z} = unit.position
    {cx, y, cz} = marker(@earth_room)
    angle = :math.atan2(cz - z, cx - x)
    dx = :math.cos(angle)
    dz = :math.sin(angle)

    pack =
      for {id, side} <- Enum.zip(ids, [-1.5, 1.5]),
          do: {id, {x + 3 * dx - side * dz, y, z + 3 * dz + side * dx}}

    {actions, runs} = spawn_pack(runs, objective, pack, unit.guid)
    {Controls.open(unit.guid) ++ actions, runs}
  end

  defp read_cube(ctx, guid, objective) do
    with %PublicEvent{} = event <- state(ctx)[guid],
         true <- active?(event, objective) and quest_active?(ctx, guid) do
      {event, actions} = cube_step(ctx, guid, event, objective)
      {actions, Map.put(state(ctx), guid, event)}
    else
      _ -> :ok
    end
  end

  # The client offers no activation for a cube already in the player's collection, so on a repeat
  # visit nothing tells the player to stop at it. It counts once its step is active and the player
  # is in its room; the pad behind it would stay dark for someone who ran past.
  defp collected_cube(ctx, player, event) do
    Enum.find_value(@cubes, fn {objective, known, _, id} ->
      if active?(event, objective) and
           Datacubes.has?(PlayerCache.datacubes(player.character_id), :datacube, id) and
           Enum.any?(
             Context.creatures(ctx, known),
             &(in_cube_room?(player, &1) and not Context.hidden_from?(ctx, player.guid, &1.guid))
           ),
         do: objective
    end)
  end

  defp cube_step(ctx, guid, event, objective) do
    {event, actions} = check_step(ctx, guid, event, objective)

    farewell =
      case objective do
        @cube -> Enum.flat_map(chamber_drusera(ctx), &Epilogue.farewell(guid, &1))
        @lab_cube -> lab_cube_scene(ctx, guid)
        _ -> []
      end

    {event, actions ++ farewell}
  end

  # A cube the player knows counts as the Command Construct falls: she puts the Avatar to sleep all the same.
  defp lab_cube_scene(ctx, guid) do
    cond do
      Context.spawned(ctx, :avatar) == [] -> Scenes.play(guid, :cube)
      guide_at(ctx, guid, @control) -> Scenes.play(guid, :cube_in_sleep)
      # (`{:guide_cast, guid}` plays `:late_sleep` when she is back)
      true -> []
    end
  end

  defp chamber_drusera(ctx) do
    for %{guid: unit, position: at} <- Context.creatures(ctx, @drusera),
        near_marker?(at, @definition.locations[@speak], 10.0),
        do: unit
  end

  defp guide(guid), do: {:spawned, {:guide, guid}}

  defp introduce(guid) do
    [
      {:spawn, @apparition, marker(@meeting),
       tag: {:apparition, guid}, only_for: guid, faction: 219, birth: true},
      {:set_flags, apparition(guid), %{passive: true, invulnerable: true}},
      {:cast, apparition(guid), 48_593, apparition(guid)}
    ] ++ Scenes.play(guid, :intro)
  end

  # No message to the client renames a unit: Drusera takes the apparition's place. Her model rises from the floor for
  # some 2 s whenever a client is sent her, so she does that below it, out of sight and out of reach, and is put on the
  # apparition's spot when her name is due.
  defp wait_below(guid) do
    {x, y, z} = marker(@meeting)

    [
      {:spawn, @drusera, {x, y - @below, z},
       tag: {:guide, guid}, only_for: guid, faction: 219, keep_height: true},
      {:set_flags, guide(guid), %{passive: true, invulnerable: true}}
    ]
  end

  defp name_her(guid), do: [{:put, guide(guid), marker(@meeting)}, remove_apparition(guid)]

  # The step's target group names the apparition too, and the client would offer the talk with her: a unit in use has
  # no mark and no prompt. The recording shows neither before her name.
  defp unnamed(ctx, guid) do
    for unit <- Context.spawned(ctx, {:apparition, guid}),
        do: {:packet, guid, %ServerUnitInUse{unit_id: unit, in_use: true}}
  end

  defp apparition(guid), do: {:spawned, {:apparition, guid}}
  defp remove_apparition(guid), do: {:despawn, apparition(guid)}

  # She is somewhere else than she was: she dissolves there and takes shape here.
  defp place_guide(guid, at, towards) do
    [
      remove_guide(guid),
      {:spawn, @drusera, at,
       tag: {:guide, guid},
       only_for: guid,
       faction: 219,
       birth: true,
       yaw: BezgelorCore.Telegraph.angle_to(at, towards)},
      {:set_flags, guide(guid), %{passive: true, invulnerable: true}}
    ]
  end

  defp to_console(ctx, guid) do
    if guide_at(ctx, guid, @control),
      do: [],
      else: place_guide(guid, marker(@control), marker(@arena))
  end

  defp remove_guide(guid), do: {:despawn, guide(guid)}
  defp walk_to(guid, location), do: {:move_to, guide(guid), marker(location), @guide_speed}

  # The recorded greetings are voiced unit lines. What she says after them
  # has separate, unvoiced LocalizedText rows (`Scenes`).
  defp voice(guid, speaker, text) do
    {:packet, guid, %ServerStoryTextUnit{unit_id: speaker, text_id: text, text_bubble: false}}
  end

  defp talk(ctx, guid, event, unit) do
    guide? = unit.guid in Context.spawned(ctx, {:guide, guid})

    cond do
      guide? and active?(event, @meet) ->
        advance(ctx, guid, event, @meet, [
          voice(guid, unit.guid, 505_657) | Scenes.play(guid, :meeting)
        ])

      guide? and active?(event, @briefing) ->
        advance(ctx, guid, event, @briefing, [
          voice(guid, unit.guid, 505_467) | Scenes.play(guid, :briefing)
        ])

      active?(event, @speak) and in_chamber?(unit.position) ->
        advance(ctx, guid, event, @speak, [
          voice(guid, unit.guid, 505_692) | Epilogue.reveal(guid, unit.guid)
        ])

      true ->
        :ok
    end
  end

  defp console_actions(ctx, guid, @core) do
    to_console(ctx, guid) ++ Scenes.play(guid, :core)
  end

  defp console_actions(_ctx, guid, @security), do: Scenes.play(guid, :security)
  defp console_actions(_ctx, guid, @personnel), do: Scenes.play(guid, :personnel)
  defp console_actions(_ctx, guid, @mainframe), do: doors(:open) ++ Scenes.play(guid, :mainframe)

  defp console_actions(_ctx, guid, @earth_fire) do
    Scenes.play(guid, :earth_fire) ++
      Elements.start(guid, :earth) ++ Elements.start(guid, :fire)
  end

  defp console_actions(_ctx, guid, @water_air), do: Scenes.play(guid, :water_air)

  defp console_actions(_ctx, guid, @life),
    do: [{:talking_head, guid, {:text, 442_821, @drusera}}]

  defp console_actions(_ctx, guid, @logic),
    do: [{:talking_head, guid, {:text, 442_832, @drusera}}]

  # What waits for the player, until its timer (`{:hush, what, guid}`) or a reload ends the wait.
  defp hush(runs, _guid, []), do: runs

  defp hush(runs, guid, kinds),
    do: Map.update(runs, :hush, %{guid => kinds}, &Map.put(&1, guid, kinds))

  defp hushed?(runs, guid, what), do: what in (get_in(runs, [:hush, guid]) || [])

  defp looks(ctx, guid, event) do
    for {id, look} <- Controls.looks(event),
        action <- Lines.look(ctx, guid, id, look),
        do: action
  end

  defp scene_step(ctx, guid, step) do
    case step do
      {:say, who, text} -> Lines.say(ctx, guid, speaker(guid, who), text)
      {:say, who, text, name} -> Lines.say(ctx, guid, speaker(guid, who), text, name)
      {:datachron, who, texts} -> [{:talking_head, guid, lines(portrait(who), texts)}]
      {:calls, ids} -> [{:talking_head, guid, ids}]
      {:walk, :personnel} -> [walk_to(guid, @personnel_guide)]
      {:place, :console} -> to_console(ctx, guid)
      {:place, :mainframe} -> place_guide(guid, @beside_mainframe, marker(39_022))
      :looks -> looks(ctx, guid, event_of(state(ctx)[guid]))
      :unnamed -> unnamed(ctx, guid) ++ wait_below(guid)
      :named -> name_her(guid)
      :dismiss -> [remove_guide(guid)]
    end
  end

  defp speaker(guid, :guide), do: guide(guid)
  defp speaker(guid, :apparition), do: apparition(guid)
  defp speaker(_guid, :avatar), do: {:spawned, :avatar}
  defp speaker(guid, {:panel, id}), do: Controls.voice(guid, id)
  defp speaker(_guid, who), do: who

  defp portrait(:guide), do: @drusera
  defp portrait(:avatar), do: @avatar

  defp lines(speaker, ids), do: for(id <- ids, do: {:text, id, speaker})

  # Share each encounter without letting a late group member block other rooms.
  # Count deaths of tagged units, never a disappearance
  # (a wipe, failed spawn or missing unit retries the unfinished pack).
  @impl true
  def on_unit_death(%{guid: unit}, _killer, ctx) do
    fights = Map.get(state(ctx), :fights, %{})

    with {room, {objective, remaining, pod}} <-
           Enum.find(fights, fn {room, _} -> unit in Context.spawned(ctx, {:attackers, room}) end) do
      if remaining > 1 do
        {[], put_in(state(ctx), [:fights, room], {objective, remaining - 1, pod})}
      else
        runs = Map.put(state(ctx), :fights, Map.delete(fights, room))
        # Let the zone expire the corpses, including the Command Console's death animation.
        # A very fast kill can precede the guide's return from the second panel.
        cleanup = if objective == @command, do: [{:timer, :dismiss_avatar, 8_000}], else: []

        for {guid, event} <- fighters(ctx, runs, objective),
            pod == nil or get_in(runs, [:spent, guid, objective]) != pod,
            reduce: {cleanup ++ Controls.close(pod), runs} do
          {actions, runs} ->
            amount = credit(objective, event)
            {event, out} = step(event, objective, guid, Context.now(ctx), amount)
            {hide, runs} = consume(ctx, runs, guid, objective, event, pod)
            {held, runs} = name_step(runs, guid)

            actions =
              actions ++ held ++ packets(out, guid) ++ hide ++ cleared(guid, objective, event)

            {actions, Map.put(runs, guid, event)}
        end
      end
    else
      _ -> :ok
    end
  end

  defp consume(_ctx, runs, _guid, _objective, _event, nil), do: {[], runs}

  defp consume(ctx, runs, guid, objective, event, pod) do
    room = if objective == @earth, do: :earth, else: :fire

    if active?(event, objective) do
      position = Context.creature(ctx, pod).position
      hide = [{:hide_from, guid, pod} | Elements.spent(guid, room, position)]
      {hide, put_in(runs, [:spent, Access.key(guid, %{}), objective], pod)}
    else
      {Controls.hide(guid, objective) ++ Elements.stop(guid, room), runs}
    end
  end

  defp credit(@modules, _event), do: 5

  # Retail shows 4/7 after one pair. Commit the pair together so a wipe
  # cannot grant a second award for the same first kill.
  defp credit(id, event) when id in [@earth, @fire],
    do: if(event.objectives[id].count == 4, do: 3, else: 4)

  defp credit(_, _event), do: 1

  defp cleared(guid, @modules, event) do
    case event.objectives[@modules].count do
      5 ->
        [{:talking_head, guid, [4985, 4988, 4986, 4989]}]

      10 ->
        [{:talking_head, guid, [4987, 4990, 4993]}]

      15 ->
        [
          walk_to(guid, @security_guide),
          {:talking_head, guid, 6596}
        ]
    end
  end

  defp cleared(guid, @command, _event) do
    [
      walk_to(guid, @control),
      {:timer, {:guide_cast, guid}, 1, :avatar},
      {:talking_head, guid, {:text, 441_258, @avatar}}
    ]
  end

  defp cleared(guid, id, event) when id in [@earth, @fire] do
    if done?(event, @earth) and done?(event, @fire),
      do: [transferred(guid, event, @water_air) | Controls.transferred(guid, 48_306)],
      else: []
  end

  defp cleared(guid, @life_boss, _event), do: [{:talking_head, guid, {:text, 442_829, @drusera}}]

  defp cleared(guid, @logic_boss, _event) do
    [
      {:talking_head, guid, lines(@drusera, 442_833..442_834)}
      | Controls.wake_mainframe(guid)
    ]
  end

  # Her line after a transfer, while the `other` one waits and once both are done. Which one comes first is the player's
  # choice; the recordings show earth and fire first.
  defp transferred(guid, event, other) do
    texts = if done?(event, other), do: 442_816..442_818, else: [442_789]
    {:talking_head, guid, lines(@drusera, texts)}
  end

  @impl true
  def on_timer(:check, _data, ctx) do
    {fights, players} = Map.pop(state(ctx), :fights, %{})
    {spent, players} = Map.pop(players, :spent, %{})
    {holdout, players} = Map.pop(players, :holdout, {MapSet.new(), Hazards.initial_pressure()})
    {seen, players} = Map.pop(players, :cues, %{})
    {contests, players} = Map.pop(players, :contests, %{})
    {fires, players} = Map.pop(players, :fires, %{})
    {hush, players} = Map.pop(players, :hush, %{})
    {held, players} = Map.pop(players, :held, %{})
    {looked, players} = Map.pop(players, :looks, %{})

    {actions, runs} =
      Enum.reduce(players, {[], %{}}, fn {guid, event}, {actions, runs} ->
        {next, out} = check(ctx, guid, event)
        runs = if next == nil, do: runs, else: Map.put(runs, guid, next)
        {actions ++ out, runs}
      end)

    active_run? = Enum.any?(Context.players(ctx), &Map.has_key?(runs, &1.guid))
    timer = if active_run?, do: [{:timer, :check, @check_ms}], else: []
    avatar = if map_size(runs) == 0, do: [{:despawn, {:spawned, :avatar}}], else: []
    present = Map.keys(runs)
    runs = Map.merge(runs, %{hush: Map.take(hush, present), held: Map.take(held, present)})
    {screens, looked} = screens(ctx, runs, looked)
    {prompts, runs} = cues(ctx, runs, seen)
    escaping = for {guid, stages} <- runs.cues, @escape in stages, do: guid
    {warnings, fires} = FireWarnings.sync(ctx, escaping, fires)
    {beams, runs} = contests(ctx, runs, contests)
    holders = MapSet.new(fighters(ctx, runs, @holdout), &elem(&1, 0))
    {survival, runs} = holdout(runs, holders, holdout)
    runs = Map.put(runs, :spent, Map.take(spent, Map.keys(runs)))
    {combat, runs} = combat(ctx, runs, fights)

    {warnings ++
       beams ++ actions ++ screens ++ avatar ++ prompts ++ survival ++ combat ++ timer,
     runs |> Map.put(:fires, fires) |> Map.put(:looks, looked)}
  end

  def on_timer(:dismiss_avatar, _data, ctx) do
    if avatar_needed?(ctx, state(ctx)), do: :ok, else: [{:despawn, {:spawned, :avatar}}]
  end

  def on_timer({:forget, guid}, _data, ctx) do
    if Context.player(ctx, guid) == nil do
      runs = forget(state(ctx), guid)
      {cleanup(guid) ++ close_empty_lab(ctx, runs, guid) ++ [{:timer, :check, @check_ms}], runs}
    else
      :ok
    end
  end

  def on_timer({:scene, guid}, [{at, step} | rest], ctx) do
    case state(ctx)[guid] do
      nil -> :ok
      _ -> scene_step(ctx, guid, step) ++ Scenes.next(guid, at, rest)
    end
  end

  def on_timer({:tracker, guid}, _data, ctx), do: name_step(state(ctx), guid)

  def on_timer({:hush, what, guid}, _data, ctx) do
    {[],
     update_in(state(ctx), [Access.key(:hush, %{}), Access.key(guid, [])], &List.delete(&1, what))}
  end

  def on_timer({:holdout, guid}, _data, ctx) do
    with {^guid, event} <- List.keyfind(fighters(ctx, state(ctx), @holdout), guid, 0) do
      advance(
        ctx,
        guid,
        event,
        @holdout,
        panel_says(ctx, guid, 444_181) ++
          Controls.transferred(guid, 48_307) ++
          [transferred(guid, event, @earth_fire)]
      )
    else
      _ -> :ok
    end
  end

  def on_timer({:water_light, guid}, index, ctx) do
    runs = state(ctx)

    with {holders, _} <- runs[:holdout],
         true <- MapSet.member?(holders, guid),
         true <- List.keymember?(fighters(ctx, runs, @holdout), guid, 0) do
      Elements.water_light(guid, index)
    else
      _ -> :ok
    end
  end

  def on_timer({:transfer, guid}, text, ctx) do
    if List.keymember?(fighters(ctx, state(ctx), @holdout), guid, 0) do
      next = if text < 444_180, do: [transfer_update(guid, text + 1)], else: []
      panel_says(ctx, guid, text) ++ next
    else
      :ok
    end
  end

  def on_timer({:lab_hazard, stage, guid}, kind, ctx) when stage in [:escape, :field] do
    with %PublicEvent{} = event <- state(ctx)[guid],
         true <- active?(event, @escape) and quest_active?(ctx, guid) do
      Hazards.tick(stage, guid, kind, ctx)
    else
      _ -> :ok
    end
  end

  def on_timer(:anomalies, index, ctx) do
    runs = state(ctx)

    with {holders, previous} <- runs[:holdout] do
      pressure = Hazards.next_pressure(previous)

      updates =
        for {guid, _} <- fighters(ctx, runs, @holdout),
            MapSet.member?(holders, guid),
            packet <- Hazards.pressure(guid, pressure, :update),
            do: packet

      {wave, next} =
        if updates != [] and Hazards.peak?(pressure) do
          {anomalies(ctx, index), rem(index + 1, 4)}
        else
          {[], index}
        end

      {updates ++ wave ++ [{:timer, :anomalies, 1_000, next}],
       Map.put(runs, :holdout, {holders, pressure})}
    else
      nil -> :ok
    end
  end

  def on_timer({:guide_cast, guid}, phase, ctx) do
    with %PublicEvent{} = event <- state(ctx)[guid],
         true <- quest_active?(ctx, guid),
         # A player can read the cube before she is back at the console: she still puts the Avatar to sleep.
         early? =
           phase == :avatar and active?(event, @briefing) and Context.spawned(ctx, :avatar) != [],
         true <- active?(event, @lab_cube) or early?,
         [actor] <- Context.spawned(ctx, {:guide, guid}),
         %{alive?: true, position: pos} <- Context.creature(ctx, actor) do
      cond do
        not near_marker?(pos, @control, 0.5) ->
          [{:timer, {:guide_cast, guid}, @check_ms, phase}]

        phase == :avatar ->
          # Spell 47158 has a two-second cast. Keep its target through SpellGo.
          [
            {:face, {:spawned, :avatar}, pos},
            {:cast, guide(guid), 47_158, {:spawned, :avatar}, hold_facing: true},
            {:timer, :dismiss_avatar, 2_500},
            {:timer, {:guide_cast, guid}, 2_500, :cube}
          ] ++ Scenes.play(guid, if(early?, do: :late_sleep, else: :sleep))

        phase == :cube ->
          player = Context.player(ctx, guid)
          found = PlayerCache.datacubes(player.character_id)

          target =
            if Datacubes.has?(found, :datacube, 573), do: 48_443, else: 48_444

          [{:cast, guide(guid), 62_891, {:creature_id, target}, hold_facing: true}]
      end
    else
      _ -> :ok
    end
  end

  def on_timer({:chamber_guide, guid}, _data, _ctx),
    do: [{:show_to, guid, {:creature_id, @drusera}}]

  def on_timer({:epilogue, key, guid}, data, ctx) do
    case state(ctx)[guid] do
      %PublicEvent{} = event ->
        step =
          Enum.find_value([{@cube, :cube}, {@return, :return}, {@escape, :escape}], fn {id, step} ->
            if active?(event, id), do: step
          end)

        # The chamber's datacube comes with the words that offer it.
        cube =
          if step == :cube and Epilogue.offers_cube?(key),
            do: chamber_cube(guid, :show_to),
            else: []

        Epilogue.on_timer(ctx, guid, key, data, step) ++ cube

      _ ->
        :ok
    end
  end

  def on_timer({:rescue_scene, guid}, _data, ctx) do
    case state(ctx)[guid] do
      {:blasting, event} ->
        if match?(%{alive?: true}, Context.player(ctx, guid)) and quest_active?(ctx, guid) do
          clear =
            for unit <- Context.spawned(ctx, {:lab_fires, guid}),
                %{position: at} <- [Context.creature(ctx, unit)],
                Hazards.before_camera?(at),
                do: {:despawn, unit}

          actions = [
            {:cinematic, guid, OpeningDoorsRescue},
            {:timer, {:evacuate, guid}, OpeningDoorsRescue.duration_ms() + @cinematic_grace_ms}
          ]

          {clear ++ actions, Map.put(state(ctx), guid, {:rescuing, event})}
        else
          {[escape_status(guid, event, :active)], Map.put(state(ctx), guid, event)}
        end

      _ ->
        :ok
    end
  end

  def on_timer({:evacuate, guid}, _data, ctx), do: evacuate(ctx, guid)

  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_cinematic_end(guid, OpeningDoorsRescue, ctx), do: evacuate(ctx, guid)

  # Played to its end or skipped.
  def on_cinematic_end(guid, OpeningDoorsGenesis, _ctx),
    do: [{:cancel_timer, {:chamber_guide, guid}}, {:show_to, guid, {:creature_id, @drusera}}]

  def on_cinematic_end(_guid, _cinematic, _ctx), do: :ok

  defp evacuate(ctx, guid) do
    with {:rescuing, event} <- state(ctx)[guid],
         %{alive?: true} <- Context.player(ctx, guid),
         true <- quest_active?(ctx, guid) do
      case step(event, @escape, guid, Context.now(ctx)) do
        {%PublicEvent{status: :success}, out} ->
          finish = [
            {:cancel_timer, {:evacuate, guid}},
            {:advance_objective, guid, discover_objective(ctx, guid), 1},
            {:leave_instance, guid}
          ]

          {packets(out, guid) ++
             Hazards.stop(guid) ++ Controls.stop(guid) ++ Epilogue.clear(guid) ++ finish,
           forget(state(ctx), guid)}

        {event, out} ->
          {packets(out, guid), Map.put(state(ctx), guid, event)}
      end
    else
      # If the player died while the rescue was playing, allow another attempt.
      _ ->
        case state(ctx)[guid] do
          {:rescuing, event} ->
            {[escape_status(guid, event, :active)], Map.put(state(ctx), guid, event)}

          _ ->
            :ok
        end
    end
  end

  # The Water and Air panel's quarter announcements.
  defp panel_says(ctx, guid, text),
    do: Lines.say(ctx, guid, Controls.voice(guid, 48_307), text, 440_415)

  # The client is sent a console anew, in its own look, as the player comes back to its part of the lab.
  defp screens(ctx, runs, looked) do
    Enum.reduce(runs, {[], %{}}, fn
      {guid, run}, {actions, now} when is_integer(guid) and run != nil ->
        case Context.player(ctx, guid) do
          %{position: at} ->
            part = part(at)

            if looked[guid] == part,
              do: {actions, Map.put(now, guid, part)},
              else: {looks(ctx, guid, event_of(run)) ++ actions, Map.put(now, guid, part)}

          _ ->
            {actions, now}
        end

      _, acc ->
        acc
    end)
  end

  defp part({_, y, _}) when y < -400, do: :chamber
  defp part({_, _, z}) when z < -120, do: :core
  defp part(_position), do: :lab

  # Deliver each room cue once, even if the player backs away and approaches again.
  # Keep event progress independent of the animation or the guide's travel time.
  defp cues(ctx, runs, seen) do
    {actions, current} =
      Enum.reduce(runs, {[], %{}}, fn {guid, run}, {actions, current} ->
        with %PublicEvent{} = event <- run,
             %{alive?: true, position: pos} <- Context.player(ctx, guid) do
          # (one stage, not a list, in a run from before this)
          known = List.wrap(seen[guid])

          {out, known} =
            for stage <- @cued, active?(event, stage), stage not in known, reduce: {[], known} do
              {out, known} ->
                case cue(ctx, guid, stage, pos) do
                  [] -> {out, known}
                  more -> {out ++ more, [stage | known]}
                end
            end

          {actions ++ out, Map.put(current, guid, known)}
        else
          _ -> {actions, current}
        end
      end)

    {actions, Map.put(runs, :cues, current)}
  end

  defp cue(ctx, guid, stage, _pos) when stage in [@security, @personnel] do
    {destination, panel} =
      if stage == @security, do: {@security_guide, 48_303}, else: {@personnel_guide, 48_302}

    if guide_at(ctx, guid, destination) do
      text = if stage == @security, do: 441_251, else: 441_253

      [
        {:cast, guide(guid), 47_159, {:creature_id, panel}, hold_facing: true}
        | Lines.say(ctx, guid, guide(guid), text)
      ]
    else
      []
    end
  end

  defp cue(_ctx, guid, @speak, pos) do
    if near_marker?(pos, @definition.locations[@speak], 40.0),
      do: [
        {:hide_from, guid, {:creature_id, @drusera}},
        {:cinematic, guid, OpeningDoorsGenesis},
        {:timer, {:chamber_guide, guid}, OpeningDoorsGenesis.duration_ms() - @birth_ms}
      ],
      else: []
  end

  defp cue(_ctx, guid, @escape, _pos),
    do: Hazards.start(:escape, guid)

  defp cue(_ctx, guid, stage, pos) when stage in [@earth_fire, @water_air] do
    {room, message} = if stage == @earth_fire, do: {@earth_room, 6614}, else: {@water_room, 6613}
    if near_marker?(pos, room, @room_radius), do: [{:talking_head, guid, message}], else: []
  end

  defp guide_at(ctx, guid, location) do
    with [actor] <- Context.spawned(ctx, {:guide, guid}),
         %{alive?: true, position: pos} <- Context.creature(ctx, actor),
         true <- near_marker?(pos, location, 0.5) do
      actor
    else
      _ -> nil
    end
  end

  # The avatar is shared. The beam target and poses are private to
  # the viewer whose guide is currently holding off the avatar.
  defp contests(ctx, runs, previous) do
    pairs =
      for {guid, %PublicEvent{} = event} <- runs,
          active?(event, @modules),
          not hushed?(runs, guid, :contest),
          %{alive?: true} <- [Context.player(ctx, guid)],
          actor = guide_at(ctx, guid, @control),
          avatar <- Context.spawned(ctx, :avatar),
          into: %{},
          do: {guid, {actor, avatar}}

    stop =
      Enum.flat_map(previous, fn {guid, token} ->
        if Map.has_key?(pairs, guid), do: [], else: Contest.stop(guid, token)
      end)

    {actions, current} =
      Enum.reduce(pairs, {stop, Map.take(previous, Map.keys(pairs))}, fn {guid, {actor, avatar}},
                                                                         {actions, current} ->
        cue = if current[guid], do: [], else: [voice(guid, avatar, 340_665)]
        {frames, token} = Contest.tick(ctx, guid, actor, avatar, current[guid])
        {actions ++ cue ++ frames, Map.put(current, guid, token)}
      end)

    {actions, Map.put(runs, :contests, current)}
  end

  defp avatar_needed?(ctx, runs) do
    Enum.any?(runs, fn {guid, run} ->
      is_integer(guid) and Context.player(ctx, guid) != nil and
        needs_avatar?(event_of(run))
    end)
  end

  defp needs_avatar?(event),
    do: Enum.any?([@modules, @security, @personnel, @command], &active?(event, &1))

  defp engage_avatar(ctx) do
    if Context.spawned(ctx, :avatar) == [] do
      [
        {:spawn, @avatar, marker(@avatar_place),
         tag: :avatar,
         faction: 219,
         yaw: BezgelorCore.Telegraph.angle_to(marker(@avatar_place), marker(@control))},
        {:set_flags, {:spawned, :avatar}, %{passive: true, invulnerable: true, stationary: true}}
      ]
    else
      []
    end
  end

  # Survive in the room continuously. Leaving or dying cancels that player's
  # clock. Killing an anomaly buys time but never completes the objective.
  defp holdout(runs, current, {previous, pressure}) do
    cancel =
      Enum.flat_map(MapSet.difference(previous, current), fn guid ->
        [
          {:cancel_timer, {:holdout, guid}},
          {:cancel_timer, {:transfer, guid}}
        ] ++ Elements.stop(guid, :water_air) ++ Hazards.pressure(guid, nil, :remove)
      end)

    start =
      Enum.flat_map(MapSet.difference(current, previous), fn guid ->
        [
          {:timer, {:holdout, guid}, @holdout_ms},
          transfer_update(guid, 444_178)
        ] ++ Hazards.pressure(guid, pressure, :enable) ++ Elements.start(guid, :water_air)
      end)

    cond do
      MapSet.size(current) > 0 ->
        tick = if MapSet.size(previous) == 0, do: [{:timer, :anomalies, 1_000, 0}], else: []
        {cancel ++ start ++ tick, Map.put(runs, :holdout, {current, pressure})}

      MapSet.size(previous) > 0 ->
        {cancel ++ stop_anomalies(), runs}

      true ->
        {[], runs}
    end
  end

  defp transfer_update(guid, text), do: {:timer, {:transfer, guid}, div(@holdout_ms, 4), text}

  defp stop_anomalies,
    do: [{:cancel_timer, :anomalies}, {:despawn, {:alive, {:spawned, :anomalies}}}]

  # Four peaks in the recorded transfer. Don't stack a fresh pair on
  # survivors of an earlier wave if the room is still fighting them.
  defp anomalies(ctx, index) do
    id = if index == 1, do: 48_118, else: 48_071

    alive =
      Enum.count(Context.spawned(ctx, :anomalies), fn guid ->
        match?(%{alive?: true}, Context.creature(ctx, guid))
      end)

    for position <- Enum.drop(Elements.water_positions(), alive),
        do: {:spawn, id, position, tag: :anomalies, faction: 233, aggro: true}
  end

  defp fighters(ctx, runs, objective) do
    location = @definition.locations[objective]

    radius =
      cond do
        location == @arena -> @arena_radius
        objective in [@life_boss, @logic_boss] -> @boss_radius
        true -> @room_radius
      end

    for {guid, %PublicEvent{} = event} <- runs,
        active?(event, objective),
        %{alive?: true, position: pos} <- [Context.player(ctx, guid)],
        near_marker?(pos, location, radius),
        quest_active?(ctx, guid),
        do: {guid, event}
  end

  defp combat(ctx, runs, fights) do
    rooms = [
      @arena,
      @earth_room,
      @definition.locations[@life_boss],
      @definition.locations[@logic_boss]
    ]

    Enum.reduce(rooms, {[], Map.put(runs, :fights, fights)}, fn room, {actions, runs} ->
      {out, runs} = room_combat(ctx, runs, room, fights[room])
      {actions ++ out, runs}
    end)
  end

  defp room_combat(ctx, runs, room, {objective, remaining, pod}) do
    tag = {:attackers, room}

    alive =
      Enum.count(Context.spawned(ctx, tag), fn guid ->
        match?(%{alive?: true}, Context.creature(ctx, guid))
      end)

    if alive == remaining and fighters(ctx, runs, objective) != [] do
      {[], runs}
    else
      {[{:despawn, {:alive, {:spawned, tag}}}] ++ Controls.close(pod),
       Map.update!(runs, :fights, &Map.delete(&1, room))}
    end
  end

  # Earth and Fire require a fresh decanter interaction after a wipe.
  defp room_combat(_ctx, runs, @earth_room, nil), do: {[], runs}

  defp room_combat(ctx, runs, @arena, nil) do
    cond do
      ready(ctx, runs, @command, :command) != [] ->
        spawn_pack(runs, @command, [{48_135, marker(@arena)}])

      (players = ready(ctx, runs, @modules, :constructs)) != [] ->
        # Module increments are visible in the recording. Pack sizes are designed.
        count = Enum.max(for {_, event} <- players, do: event.objectives[@modules].count)

        {x, y, z} = @east

        pack =
          case count do
            0 -> [{48_130, @west}]
            5 -> [{48_131, {x - 1.5, y, z}}, {48_132, {x + 1.5, y, z}}]
            10 -> [{48_131, @west}, {48_133, @east}]
          end

        spawn_pack(runs, @modules, pack)

      true ->
        {[], runs}
    end
  end

  defp room_combat(ctx, runs, room, nil) do
    {objective, boss} =
      if room == @definition.locations[@life_boss],
        do: {@life_boss, 48_217},
        else: {@logic_boss, 48_136}

    if fighters(ctx, runs, objective) == [],
      do: {[], runs},
      else: spawn_pack(runs, objective, [{boss, marker(room)}])
  end

  defp ready(ctx, runs, objective, what) do
    for {guid, _} = fighter <- fighters(ctx, runs, objective),
        not hushed?(runs, guid, what),
        do: fighter
  end

  defp spawn_pack(runs, objective, pack, pod \\ nil) do
    room = @definition.locations[objective]
    tag = {:attackers, room}

    enemies = {:alive, {:spawned, tag}}
    boss? = objective in [@life_boss, @logic_boss]
    opts = [tag: tag, faction: 233, aggro: true]
    opts = if boss?, do: [keep_height: true] ++ opts, else: opts
    actors = for {id, position} <- pack, do: {:spawn, id, position, opts}

    # The two transfers materialize on the raised cores before chasing.
    hold = if boss?, do: [{:hold, enemies, 4_000}], else: []

    {actors ++ hold ++ [{:set_leash, enemies, @arena_radius}],
     put_in(runs, [:fights, room], {objective, length(pack), pod})}
  end

  defp check(ctx, guid, run) do
    player = Context.player(ctx, guid)

    cond do
      player == nil ->
        {run, []}

      not quest_active?(ctx, guid) ->
        {_event, out} = PublicEvent.leave(event_of(run), guid, :left_area)
        {nil, cleanup(guid) ++ packets(out, guid)}

      not player.alive? or match?({phase, _} when phase in [:blasting, :rescuing], run) ->
        {run, []}

      active?(run, @investigate) and near_marker?(player.position, @meeting, @appearance_range) ->
        # The model's birth sequence plays at the threshold of Core Control,
        # well after the player has loaded into the arrival hall.
        intro =
          if Context.spawned(ctx, {:guide, guid}) ++ Context.spawned(ctx, {:apparition, guid}) ==
               [],
             do: introduce(guid),
             else: []

        if near_marker?(player.position, @meeting, @talk_range) do
          {event, out} = check_step(ctx, guid, run, @investigate)
          {event, intro ++ out}
        else
          {run, intro}
        end

      objective = collected_cube(ctx, player, run) ->
        cube_step(ctx, guid, run, objective)

      active?(run, @enter) and in_chamber?(player.position) ->
        {event, packets} = check_step(ctx, guid, run, @enter)
        {event, packets ++ chamber_visibility(guid, :hide_from) ++ Elements.start(guid, :chamber)}

      active?(run, @return) and near_marker?(player.position, @lab_pad, 6.0) ->
        {event, packets} = check_step(ctx, guid, run, @return)
        scene = Epilogue.lab(guid, &marker/1, marker(@lab_pad))
        {event, packets ++ Elements.stop(guid, :chamber) ++ Epilogue.stop(guid) ++ scene}

      active?(run, @escape) and at_exit?(player.position) ->
        # The step leaves the tracker as the blast throws the player down.
        {{:blasting, run},
         [
           escape_status(guid, run, :succeeded)
           | Epilogue.stop(guid) ++ Hazards.stop_attacks(guid) ++ Hazards.blast(guid)
         ]}

      true ->
        {run, []}
    end
  end

  # The rounded doorway between 38936 and 38937 starts at Z -248.
  # Allow a check beyond the sill, including a reconnect on the exit pad.
  defp at_exit?({x, y, z}),
    do: abs(x) <= 5.5 and y >= -156 and y <= -143 and z <= -248 and z >= -308

  defp check_step(ctx, guid, event, objective) do
    {event, out} = step(event, objective, guid, Context.now(ctx))
    {event, packets(out, guid)}
  end

  defp advance(ctx, guid, event, objective, extra) do
    {event, out} = step(event, objective, guid, Context.now(ctx))
    {held, runs} = name_step(Map.put(state(ctx), guid, event), guid)
    {packets, runs} = hold_step(runs, guid, objective, packets(out, guid))
    {held ++ packets ++ extra, runs}
  end

  # The tracker names the step after a console once the scene it starts is said. The step itself is taken: a reload is
  # sent the event as it stands (`arrive/2`), and the next console, talk, kill or end of the holdout first sends what is
  # still held.
  defp hold_step(runs, guid, objective, packets) do
    case @named_ms[objective] do
      nil ->
        {packets, runs}

      ms ->
        gone = @unnamed[objective]

        {now, later} =
          Enum.split_with(
            packets,
            &match?(
              {:packet, _, %ServerPublicEventObjectiveStatusUpdate{objective_id: ^gone}},
              &1
            )
          )

        {now ++ [{:timer, {:tracker, guid}, ms}],
         Map.update(runs, :held, %{guid => later}, &Map.put(&1, guid, later))}
    end
  end

  defp name_step(runs, guid) do
    case Map.pop(Map.get(runs, :held, %{}), guid) do
      {nil, _} ->
        {[], runs}

      {packets, held} ->
        {[{:cancel_timer, {:tracker, guid}} | packets], Map.put(runs, :held, held)}
    end
  end

  defp escape_status(guid, event, status) do
    step = event.objectives[@escape]

    view = %{
      status: status,
      count: step.count,
      dynamic_max: step.dynamic_max,
      ratio: step.ratio
    }

    {:packet, guid, %ServerPublicEventObjectiveStatusUpdate{objective_id: @escape, status: view}}
  end

  defp step(event, objective, guid, now, amount \\ 1) do
    # (a run keeps the definition it began with, one from before the free order the old sequence)
    event = %{event | definition: @event_definition}
    {event, out} = PublicEvent.advance(event, objective, amount, now, guid)
    {event, changes} = transfers(event, now)
    {event, updates} = PublicEvent.tick(event, now)
    {event, out ++ changes ++ updates}
  end

  # After the mainframe both transfers are open, in either order. The one the player starts takes the other off the
  # tracker until it is over (LovOx8tUx18, 4:57 to 5:19; the client's two rows are alike).
  defp transfers(event, now) do
    {off, on} =
      cond do
        not done?(event, @mainframe) ->
          {[], []}

        done?(event, @earth_fire) and not (done?(event, @earth) and done?(event, @fire)) ->
          {[@water_air], [@earth, @fire]}

        done?(event, @water_air) and not done?(event, @holdout) ->
          {[@earth_fire], [@holdout]}

        true ->
          {[], [@earth_fire, @water_air]}
      end

    changes =
      Enum.map(off, &{:deactivate, &1}) ++ Enum.map(on, &{:activate, &1})

    Enum.reduce(changes, {event, []}, fn {change, id}, {event, out} ->
      {event, more} = apply(PublicEvent, change, [event, id, now])
      {event, out ++ more}
    end)
  end

  # Each event has exactly one member. Don't forward event reward or spawn actions.
  defp packets(out, guid) do
    Enum.flat_map(out, fn
      {:send, ^guid, packet} -> [{:packet, guid, packet}]
      {:members, packet} -> [{:packet, guid, packet}]
      _ -> []
    end)
  end

  defp event_of({phase, event}) when phase in [:blasting, :rescuing], do: event
  defp event_of(event), do: event

  defp done?(event, id), do: match?(%{status: :succeeded}, event.objectives[id])
  defp active?(event, id), do: match?(%{status: :active}, event.objectives[id])

  defp quest_id(ctx, guid) do
    case Context.player(ctx, guid) do
      %{faction: faction} -> @quest_by_faction[faction]
      _ -> nil
    end
  end

  defp quest_active?(ctx, guid) do
    with quest when is_integer(quest) <- quest_id(ctx, guid),
         %QuestLog{} = log <- Context.quest_log(ctx, guid) do
      QuestLog.objective_active?(log, quest, 2)
    else
      _ -> false
    end
  end

  defp discover_objective(ctx, guid), do: Map.fetch!(@discover_by_quest, quest_id(ctx, guid))

  defp event_template do
    with %{world_id: @world, objectives: objectives} = template <- PublicEvents.template(@event),
         selected = Enum.filter(objectives, &(&1.id in @objectives)),
         true <- Enum.sort(Enum.map(selected, & &1.id)) == Enum.sort(@objectives),
         true <-
           Enum.all?(
             [
               @security_guide,
               @personnel_guide,
               @avatar_place | Map.values(@definition.locations)
             ],
             &marker/1
           ) do
      %{template | objectives: selected}
    else
      _ -> nil
    end
  end

  defp marker(id) do
    case Store.get_world_location(id) do
      {:ok, %{worldId: @world, position0: x, position1: y, position2: z}} -> {x, y, z}
      _ -> nil
    end
  end

  defp near_marker?(position, id, radius) do
    case marker(id) do
      nil -> false
      where -> Context.distance(position, where) <= radius
    end
  end

  # The chamber is a separate floor, about 600 m below the lab. Accept its
  # approach too, so a player who relogs down here needn't use both pads again.
  defp in_chamber?({x, y, z}) do
    case marker(@chamber_pad) do
      {px, py, pz} -> abs(y - py) <= 30.0 and Context.distance({x, py, z}, {px, py, pz}) <= 300.0
      _ -> false
    end
  end

  defp near_unit?(player, %{alive?: true} = unit, range),
    do: Context.distance(player.position, unit.position) <= range

  defp near_unit?(_player, _unit, _range), do: false

  defp in_cube_room?(%{position: {x, y, z}}, %{alive?: true, position: {cx, cy, cz}}),
    do:
      abs(y - cy) <= @known_cube_height and
        Context.distance({x, cy, z}, {cx, cy, cz}) <= @known_cube_range

  defp in_cube_room?(_player, _unit), do: false
end

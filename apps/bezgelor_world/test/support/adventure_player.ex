defmodule BezgelorWorld.AdventurePlayer do
  @moduledoc """
  Plays a public event by what a player can do: it shoots what an objective counts by its kill with a spell of its own class, and
  uses or talks to what it counts by its use, and only where the client offers that (`BezgelorWorld.ClientPress`). No objective is
  advanced and no event finished by hand, so an event a group cannot finish stops here at the objective it stops at for the group.

  With `floors: world` it stands on the floor of the client's map beside a unit (`BezgelorWorld.FloorPlaces`), and leaves out a unit
  no floor is near enough to: a step that needs that unit stops the event. Without, or where the floors are not known, it stands at
  the unit's own coordinates, wherever they are.

  What it does not show:

    * the way: the player is put at each place, it does not walk there;
    * the fight: a foe has one point of health when the player shoots at it, and the player's own is filled up at every move. Whether
      an event can be finished is the question, not how hard it is.

      player = AdventurePlayer.enter(zone, id: 7_710, faction: 166, at: {x, y, z}, floors: 1323)
      {:over, :success} = AdventurePlayer.play(player, 151)
      {:stopped, [361]} = AdventurePlayer.play(player, 151)   # nothing is left to do, and 361 is not done

  `ways` says which way the player takes where there are two: `:kill` (the default) or `:use`; with `:early` it shoots every unit
  whose kill the event counts as soon as the unit stands there, whatever the event asks for at that moment.
  """

  alias BezgelorCore.{AI, EntityId, Telegraph}
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.{ClientPress, FloorPlaces, PublicEvent, ScriptCase}
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Spell.{CastMethod, Caster, Unit}
  alias BezgelorWorld.Zone.{CreatureCombat, Instance}

  defstruct [:zone, :guid, :faction, :floors, ways: :kill]

  @sturdy 1_000_000_000
  # The Medic's Discharge (Spell4Base 38201): a channelled cone, three pulses.
  @medic 4
  @discharge 38_201
  @client_side_interaction 5
  # The event has stopped: the player finds nothing to do for this long, or what they do counts for nothing for that long.
  @patience_ms 8_000
  @stuck_ms 60_000

  @doc """
  A Medic enters: `id:` (character id), `faction:` (167 Exile, 166 Dominion), `level:`, `at:`, `ways:`, and `floors:`, the world whose
  units it stands beside on the client's floors.
  """
  def enter(zone, opts) do
    id = Keyword.fetch!(opts, :id)
    faction = Keyword.get(opts, :faction, 167)
    guid = EntityId.player(id)

    ScriptCase.enter(zone, client(zone, guid),
      id: id,
      position: Keyword.fetch!(opts, :at),
      health: @sturdy,
      character: %{level: Keyword.get(opts, :level, 40), class: @medic, faction_id: faction}
    )

    world = Keyword.get(opts, :floors)

    %__MODULE__{
      zone: zone,
      guid: guid,
      faction: faction,
      floors: if(world && FloorPlaces.of(world), do: world),
      ways: Keyword.get(opts, :ways, :kill)
    }
  end

  # The player's client: it wins every small game a unit opens (a castMethod 5 spell waits for its result), and reads nothing else.
  defp client(zone, guid), do: spawn_link(fn -> client_loop(zone, guid) end)

  defp client_loop(zone, guid) do
    receive do
      {:"$gen_cast", {:send_packet, :server_spell_start, data}} ->
        {:ok, cast_id, reader} = PacketReader.read_uint32(PacketReader.new(data))
        {:ok, spell4_id, _} = PacketReader.read_bits(reader, 18)
        {:ok, spell4} = BezgelorData.Store.get(:spells, spell4_id)

        if CastMethod.of(spell4) == @client_side_interaction,
          do:
            for(
              answer <- [3, 1],
              do: Instance.client_side_interaction(zone, guid, cast_id, answer)
            )

      _ ->
        :ok
    end

    client_loop(zone, guid)
  end

  @doc "Play event `id` to its end: `{:over, :success | :failure}`, or `{:stopped, objectives}` with those it was still open at."
  def play(player, id),
    do: play(player, id, %{tried: %{}, counts: nil, counted_at: now(), idle_at: nil})

  defp play(player, id, run) do
    event = event(player, id)
    run = counted(run, event)

    cond do
      event == nil ->
        {:over, nil}

      event.status != :active ->
        {:over, event.status}

      now() - run.counted_at > @stuck_ms or (run.idle_at && now() - run.idle_at > @patience_ms) ->
        {:stopped, active(event)}

      tried = act(player, event, run.tried) ->
        play(player, id, %{run | tried: tried, idle_at: nil})

      true ->
        Process.sleep(200) && play(player, id, %{run | idle_at: run.idle_at || now()})
    end
  end

  # The moment the event last counted anything.
  defp counted(run, event) do
    counts = event && for(o <- event.objective_states, do: {o.id, o.status, o.count})

    if counts == run.counts,
      do: run,
      else: %{run | counts: counts, counted_at: now(), idle_at: nil}
  end

  @doc "The event's record (nil when it does not run)."
  def event(player, id), do: ScriptCase.public_events(player.zone)[id]

  defp active(event), do: for(o <- event.objective_states, o.status == :active, do: o.id)

  # The open objectives a player can see to: those the event counts by a kill, a use or being there.
  defp open(event) do
    definition = Definitions.get(event.id)

    for o <- event.objective_states,
        o.status == :active,
        is_map_key(definition[:credit] || %{}, o.id) or place?(definition, o),
        do: o.id
  end

  defp place?(definition, o),
    do: o.id in (definition[:enter] || []) or o.type == :participants_in_trigger_volume

  # One thing a player can do for the event now: `tried` with the unit it was done to, or nil.
  defp act(player, event, tried) do
    units = living(player)
    definition = Definitions.get(event.id)
    open = open(event)

    early(player, definition, units, tried) ||
      Enum.find_value(open, &visit(player, event, definition, &1, tried)) ||
      Enum.find_value(open, &count_one(player, event, definition, &1, units, tried)) ||
      help(player, event, definition, open, units, tried)
  end

  defp early(%{ways: :early} = player, definition, units, tried),
    do: shoot_one(player, counted_kills(definition), units, tried)

  defp early(_player, _definition, _units, _tried), do: nil

  defp counted_kills(definition),
    do: for({_objective, %{kill: ids}} <- definition.credit, id <- ids, uniq: true, do: id)

  # Go to an objective's place (once: standing there is all it asks).
  defp visit(player, event, definition, objective, tried) do
    o = Enum.find(event.objective_states, &(&1.id == objective))

    with true <- place?(definition, o),
         {_, _, _} = at <- place(event.id, definition, objective),
         false <- distance(position(player), at) < 1.0 do
      go(player, at)
      tried
    else
      _ -> nil
    end
  end

  defp place(event_id, definition, objective) do
    location = (BezgelorData.PublicEvents.objective(event_id, objective) || %{})[:location] || 0

    with nil <- (definition[:centers] || %{})[objective],
         {:ok, wl} <- BezgelorData.get_world_location(location) do
      {wl.position0, wl.position1, wl.position2}
    else
      {_, _, _} = at -> at
      _ -> nil
    end
  end

  defp count_one(player, event, definition, objective, units, tried) do
    credit = definition.credit[objective] || %{kill: [], activate: [], interact: []}
    shoot = fn -> shoot_one(player, credit.kill, units, tried) end

    use_one = fn ->
      use_one(player, event, objective, credit.activate ++ credit.interact, units, tried)
    end

    if player.ways == :use, do: use_one.() || shoot.(), else: shoot.() || use_one.()
  end

  # -- shooting -------------------------------------------------------------------------------------------------------------

  defp shoot_one(player, ids, units, tried) do
    unit =
      nearest(
        player,
        units,
        tried,
        &(&1.entity.creature_id in ids and may_hurt?(player, &1) and
            Map.get(tried, &1.entity.guid, 0) < 1 and place_beside(player, &1, :kill) != nil)
      )

    if unit do
      shoot(player, unit.entity.guid)
      Map.update(tried, unit.entity.guid, 1, &(&1 + 1))
    end
  end

  @doc "May the player hurt this unit (what every spell of a player asks)?"
  def may_hurt?(player, unit),
    do:
      Caster.damageable?(Unit.target_fields(unit), %{
        type: :player,
        faction: player.faction,
        reputation: %{}
      })

  # Up to it, and fire until it is dead.
  defp shoot(player, guid, shots \\ 8)
  defp shoot(_player, _guid, 0), do: :alive

  defp shoot(player, guid, shots) do
    case Instance.get_creature(player.zone, guid) do
      %{ai: %{state: state}} = unit when state != :dead ->
        Instance.update_creature(
          player.zone,
          guid,
          &put_in(&1.entity.health, min(&1.entity.health, 1))
        )

        go(
          player,
          place_beside(player, unit, :kill) || position(player),
          CreatureCombat.current_position(unit, now())
        )

        Instance.cast_spell(player.zone, player.guid, %{
          spell4_base_id: @discharge,
          target_id: guid,
          client_cast_id: System.unique_integer([:positive])
        })

        ScriptCase.eventually(fn -> dead?(player, guid) end, 2_500)
        shoot(player, guid, shots - 1)

      _ ->
        :dead
    end
  end

  defp dead?(player, guid) do
    case Instance.get_creature(player.zone, guid) do
      %{ai: ai} -> AI.dead?(ai)
      _ -> true
    end
  end

  # -- using ---------------------------------------------------------------------------------------------------------------

  # A unit the objective counts by its use, where the client offers it.
  defp use_one(player, event, objective, ids, units, tried) do
    auras = auras(player)

    unit =
      nearest(player, units, tried, fn unit ->
        unit.entity.creature_id in ids and Map.get(tried, unit.entity.guid, 0) < 3 and
          offer(player, event, unit, auras) != nil and place_beside(player, unit, :use) != nil
      end)

    if unit do
      count = count(player, event.id, objective)
      press(player, event, unit, auras, fn -> count(player, event.id, objective) != count end)
      Map.update(tried, unit.entity.guid, 1, &(&1 + 1))
    end
  end

  # What counts is there and the client offers nothing on it: another unit of the event comes first (who gives the player what the
  # other one takes from them).
  defp help(player, event, definition, open, units, tried) do
    counted =
      for o <- open, c = definition.credit[o], c != nil, id <- c.activate ++ c.interact, do: id

    waiting? = Enum.any?(units, &(&1.entity.creature_id in counted))
    auras = auras(player)

    helper =
      waiting? &&
        nearest(player, units, tried, fn unit ->
          Map.get(tried, unit.entity.guid, 0) < 30 and unit.entity.creature_id not in counted and
            offer(player, event, unit, auras) != nil and place_beside(player, unit, :use) != nil
        end)

    if helper do
      press(player, event, helper, auras, fn -> auras(player) != auras end)
      Map.update(tried, helper.entity.guid, 1, &(&1 + 1))
    end
  end

  @doc "What the client offers the player on `unit` (`ClientPress.offer/2`)."
  def offer(player, event, unit, auras) do
    ClientPress.offer(unit.entity.creature_id, %{
      event: event.id,
      statuses: Map.new(event.objective_states, &{&1.id, &1.status}),
      entry: get_in(unit, [:spawn_def, :quest_checklist_idx]) || 0,
      entries: Map.new(event.objective_states, &{&1.id, entries(&1)}),
      auras: auras,
      faction: player.faction,
      unit_faction: unit |> ServerEntityCreate.creature_factions() |> elem(0)
    })
  end

  # The entries of a checklist as the client is sent them: those of the units that have one, else as many low bits as it counted.
  defp entries(%{entries: 0, count: count}), do: PublicEvent.checklist_mask(count)
  defp entries(%{entries: entries}), do: entries

  # Up to it, and use it. (Who attacks the player is shot first: a use waits for the end of the fight.)
  defp press(player, event, unit, auras, done?) do
    guid = unit.entity.guid
    at = CreatureCombat.current_position(unit, now())
    place = place_beside(player, unit, :use) || position(player)
    go(player, place, at)
    finish_fight(player, guid)
    go(player, place, at)

    case offer(player, event, unit, auras) do
      :talk ->
        Instance.entity_interact(player.zone, player.guid, guid)

      {:cast, _spell4} ->
        Instance.activate_unit(
          player.zone,
          player.guid,
          guid,
          :cast,
          System.unique_integer([:positive])
        )

      :plain ->
        Instance.activate_unit(player.zone, player.guid, guid, :plain)
    end

    ScriptCase.eventually(fn -> done?.() end, 7_000)
  end

  defp finish_fight(player, but) do
    for unit <- living(player, 40.0),
        AI.in_combat?(unit.ai),
        unit.entity.guid != but,
        may_hurt?(player, unit),
        do: shoot(player, unit.entity.guid, 3)
  end

  # Where the player stands to shoot or use a unit, or nil when no floor is near enough. A unit that left its place, or one a script
  # brought (its place is in no data file), stands where the server walked it: the player goes to its coordinates.
  defp place_beside(player, unit, how) do
    {x, y, z} = at = CreatureCombat.current_position(unit, now())
    beside = {x, y, z + if(how == :kill, do: 4.0, else: 1.5)}
    home = unit.spawn_position

    if player.floors && distance(at, home) < 0.5 do
      case FloorPlaces.find(player.floors, home) do
        {:ok, floor} ->
          if FloorPlaces.within?(floor, home, how, unit.entity.creature_id), do: floor

        :unknown ->
          beside
      end
    else
      beside
    end
  end

  # -- the world around ----------------------------------------------------------------------------------------------------

  @doc "The living creatures within `range` of the player (all of the map without one)."
  def living(player, range \\ 100_000.0) do
    player.zone
    |> Instance.creatures_in_range(position(player), range, false)
    |> Enum.reject(&AI.dead?(&1.ai))
  end

  # The nearest of those the player has been to the least.
  defp nearest(player, units, tried, fun) do
    at = position(player)

    units
    |> Enum.filter(fun)
    |> Enum.min_by(&{Map.get(tried, &1.entity.guid, 0), distance(at, &1.entity.position)}, fn ->
      nil
    end)
  end

  defp count(player, event_id, objective) do
    case event(player, event_id) do
      %{objective_states: states} ->
        Enum.find_value(states, &if(&1.id == objective, do: {&1.count, &1.status}))

      nil ->
        nil
    end
  end

  # The Spell4 ids of what is on the player (read in the zone's process: its state is not copied).
  defp auras(%{zone: {world, instance}, guid: guid}) do
    test = self()
    ref = make_ref()

    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      auras = get_in(state.player_info, [guid, :auras]) || %{}

      send(
        test,
        {ref,
         auras |> Map.values() |> Enum.map(&Map.get(&1, :spell4_id)) |> Enum.uniq() |> Enum.sort()}
      )

      state
    end)

    receive do
      {^ref, auras} -> auras
    end
  end

  defp go(player, at, facing \\ nil) do
    rotation = if facing, do: {Telegraph.angle_to(at, facing), 0.0, 0.0}, else: {0.0, 0.0, 0.0}
    Instance.player_moved(player.zone, player.guid, at, rotation)
    Instance.update_entity(player.zone, player.guid, &%{&1 | health: &1.max_health})
  end

  defp position(player) do
    {:ok, entity} = Instance.get_entity(player.zone, player.guid)
    entity.position
  end

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  defp now, do: System.monotonic_time(:millisecond)
end

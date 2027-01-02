defmodule BezgelorWorld.OpenWorldEventsZoneTest.Spawner do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature_id, {x, y, z}, count}, _ctx),
    do: [{:spawn, creature_id, {x / 1, y / 1, z / 1}, tag: :spawned, count: count}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.OpenWorldEventsZoneTest do
  @moduledoc """
  The generated open-world events (`public_event_open_world.json`) in a real zone instance, one for each rule they
  rest on, with the client oracle checking every packet when it is available:

    * static units tagged near the anchor (Elder Stalagmight 255),
    * units the event spawns for an objective, named by the objective's text (Organic Dismemberment 520),
    * a Script objective credited by every use of a unit with what another one gave (Battle For Sterling Lake 201),
    * activating a unit by the plain key (a unit with no activate spell) counts for an event,
    * an event named after a zone: it starts when a player enters the zone and takes the zone's players (Beast Den 539),
    * a quest that waits for the event starts it again while it rests (Moodie Altar 548).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.Telegraph
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Quest.MemoryStore

  @core 31_859
  @artillery 36_971
  @arm 40_056
  # Shatterforce Gunner, one of the Dominion's people as the artillery is.
  @gunner 25_028
  # The Medic's cone (Spell4Base).
  @discharge 38_201

  # The zone gives a player the health of its level, and there are enemies round the place who would kill it: this one
  # lives through the test.
  defp sturdy(zone, player),
    do: Instance.update_entity(zone, player, &%{&1 | health: 100_000_000, max_health: 100_000_000})

  defp zone(events),
    do: start_zone(public_events: events, scripts: [{:map, :all, BezgelorWorld.OpenWorldEventsZoneTest.Spawner, nil}])

  defp spawn_units(zone, creature_id, position, count \\ 1) do
    before = creatures_of(zone, creature_id, position, 120.0) |> Enum.map(& &1.entity.guid)
    :ok = trigger(zone, "Spawner", :on_signal, [:spawn, {creature_id, position, count}])
    (creatures_of(zone, creature_id, position, 120.0) |> Enum.map(& &1.entity.guid)) -- before
  end

  defp near({x, y, z}, dx \\ 3.0, dz \\ 3.0), do: {x + dx, y, z + dz}

  test "Elder Stalagmight (255): a static unit near the anchor starts the event and is its unit; its death ends it" do
    d = Definitions.get(255)
    zone = zone([d])
    [unit] = spawn_units(zone, 36_893, near(d.anchor, 5.0, 5.0))
    player = enter(zone, connection(), position: near(d.anchor))

    await_packet(:server_public_event_start, 4_000)
    assert %{255 => %{status: :active, units: 1}} = public_events(zone)

    damage(zone, unit, player, 100_000_000)
    await_packet(:server_public_event_end, 4_000)
    assert %{255 => %{status: :success}} = public_events(zone)
  end

  test "Organic Dismemberment (520): the event spawns the creature its objective text names; killing it ends the event" do
    d = Definitions.get(520)
    zone = zone([d])
    player = enter(zone, connection(), position: near(d.anchor), health: 100_000_000)

    await_packet(:server_public_event_start, 4_000)
    [unit] = eventually(fn -> match?([_], creatures_of(zone, 26_325, d.anchor, 120.0)) and creatures_of(zone, 26_325, d.anchor, 120.0) end, 4_000)

    damage(zone, unit.entity.guid, player, 100_000_000)
    await_packet(:server_public_event_end, 4_000)
    assert %{520 => %{status: :success}} = public_events(zone)
  end

  # Ten cores, seven of them on the shore at a time, each back 30 s after it was taken.
  @tag timeout: 180_000
  test "Battle For Sterling Lake (201): a Primal Water Core in hand arms the artillery once, the tenth ends the event" do
    d = Definitions.get(201)
    zone = zone([d])

    player =
      enter(zone, connection(),
        position: near(d.anchor),
        character: [faction_id: 166, level: 12]
      )

    :ok = sturdy(zone, player)

    await_packet(:server_public_event_start, 4_000)
    guns = creatures_of(zone, @artillery, d.anchor, 150.0)

    assert length(guns) == 3,
           "#{length(guns)} pieces of artillery stand where the cores are to be used"

    # With empty hands the press is refused, as the client would not offer it, and nothing counts afterwards either (a
    # press that was taken would count after its cast of 2 s).
    use_unit(zone, player, hd(guns))
    <<_cast::little-32, refusal::binary>> = await_packet(:server_spell_cast_result, 2_000)
    refusal = :binary.decode_unsigned(refusal, :little)
    assert {rem(refusal, 0x40000), div(refusal, 0x40000)} == {@arm, 0x11}
    refute eventually(fn -> armed(zone) > 0 end, 3_000), "a press without a core counted"

    for n <- 1..10 do
      assert take_core(zone, player, d), "no core to take for the artillery's use #{n}"
      assert armed(zone) == n - 1, "a core counts when it is used, not when it is taken"

      # The same pieces again and again: a use does not spend them.
      assert arm(zone, player, Enum.at(guns, rem(n, 3)), n),
             "use #{n} did not count: #{inspect(public_events(zone)[201][:objectives])}"

      assert eventually(fn -> not carrying?(zone, player) end, 2_000), "the core is used up"
    end

    await_packet(:server_public_event_end, 4_000)
    assert %{201 => %{status: :success}} = public_events(zone)
    await_packet(:server_experience_gained, 10_000)
    assert script_errors(zone) == []
  end

  test "Battle For Sterling Lake (201): the artillery is there to be used, no attack takes anything from it" do
    d = Definitions.get(201)
    zone = zone([d])

    exile =
      enter(zone, connection(),
        position: near(d.anchor),
        luck: false,
        character: [faction_id: 167, race: 1, class: 4, level: 12]
      )

    :ok = sturdy(zone, exile)

    await_packet(:server_public_event_start, 4_000)
    guns = creatures_of(zone, @artillery, d.anchor, 150.0)
    assert length(guns) == 3
    collect_packets_for(500)

    for %{entity: %{guid: guid, health: health}} <- guns do
      assert {:error, :invulnerable} = damage(zone, guid, exile, 100_000_000)
      assert Instance.get_creature(zone, guid).entity.health == health
    end

    # The same with a real cast: it hurts the gunner beside the piece, and not the piece.
    %{entity: %{guid: gun, health: health, position: {x, y, z}}} = hd(guns)
    [gunner] = spawn_units(zone, @gunner, {x + 1.0, y, z})
    full = Instance.get_creature(zone, gunner).entity.health
    me = {x, y, z + 3.0}

    hit? =
      Enum.any?(1..5, fn n ->
        Instance.player_moved(zone, exile, me, {Telegraph.angle_to(me, {x, y, z}), 0.0, 0.0})

        Instance.cast_spell(zone, exile, %{
          spell4_base_id: @discharge,
          target_id: gun,
          client_cast_id: n
        })

        eventually(fn -> Instance.get_creature(zone, gunner).entity.health < full end, 2_000)
      end)

    assert hit?, "the cast did not reach the gunner beside the piece"
    # (the rest of the channel, and what a kill would have paid)
    packets = collect_packets_for(2_000)
    piece = Instance.get_creature(zone, gun)
    assert piece.entity.health == health
    refute piece.ai.state == :combat

    for op <- [:server_experience_gained, :server_loot_notify],
        do: refute(List.keymember?(packets, op, 0), "#{op} for a unit nobody can kill")

    assert script_errors(zone) == []
  end

  defp use_unit(zone, player, %{entity: %{guid: guid, position: position}}) do
    :ok = Instance.update_entity_position(zone, player, position)
    Instance.activate_unit(zone, player, guid, :cast)
  end

  defp take_core(zone, player, d) do
    eventually(
      fn ->
        with %{} = core <-
               zone
               |> Instance.creatures_in_range(d.anchor, 150.0)
               |> Enum.find(&(&1.entity.creature_id == @core)) do
          use_unit(zone, player, core)
          eventually(fn -> carrying?(zone, player) end, 4_000)
        end
      end,
      60_000
    )
  end

  defp arm(zone, player, gun, n) do
    use_unit(zone, player, gun)
    eventually(fn -> armed(zone) == n end, 5_000)
  end

  defp armed(zone) do
    case public_events(zone)[201] do
      %{status: :success} -> 10
      %{objectives: %{681 => n}} -> n
    end
  end

  # "You are carrying a Primal Water Core, use it to boost the Dominion Artillery!"
  defp carrying?({world_id, instance_id}, player) do
    state = :sys.get_state(Instance.via_tuple(world_id, instance_id))

    state.player_info[player]
    |> Map.get(:auras, %{})
    |> Map.values()
    |> Enum.any?(&(&1.spell4_id == 40_055))
  end

  test "activating a unit that has no activate spell (the key) counts for an event's credit rule" do
    # Event 154 (the Dominion Ultrabot) with objective 371 credited by activating a Hycrest Citizen (7613).
    citizen = 7_613
    defs = Definitions.parse(%{"events" => [%{"id" => 154, "start" => %{"kind" => "script"}, "anchor" => [0.0, 0.0, 0.0], "radius" => 60, "credit" => %{"371" => %{"activate" => [citizen]}}}]}) |> Map.values()
    zone = zone(defs)
    player = enter(zone, connection(), position: {1.0, 0.0, 1.0})
    [npc] = spawn_units(zone, citizen, {2.0, 0.0, 2.0})
    assert :ok = activity(zone, {:start, 154, :gm})
    await_packet(:server_public_event_start, 3_000)

    Instance.activate_unit(zone, player, npc, :plain)
    await_packet(:server_public_event_end, 3_000)
    assert %{154 => %{status: :success}} = public_events(zone)
  end

  test "Beast Den (539): entering its zone starts it, the player is a member from far away, six Girrok die" do
    d = Definitions.get(539)
    assert d.start.kind == :zone and d.start.zone_id == 4111 and d.scope == :zone
    zone = zone([d])
    far = {elem(d.anchor, 0) + 900.0, elem(d.anchor, 1), elem(d.anchor, 2)}
    player = enter(zone, connection(), position: far, health: 100_000_000)

    # Outside the zone nothing starts; entering it (ClientZoneChange) does.
    Process.sleep(1_300)
    assert public_events(zone) == %{}
    Instance.zone_entered(zone, player, 4111)
    await_packet(:server_public_event_start, 4_000)
    assert %{539 => %{status: :active, members: 1}} = public_events(zone)

    girrok = eventually(fn -> match?([_, _, _, _, _, _], creatures_of(zone, 19_562, d.anchor, 120.0)) and creatures_of(zone, 19_562, d.anchor, 120.0) end, 4_000)
    for c <- girrok, do: damage(zone, c.entity.guid, player, 100_000_000)
    await_packet(:server_public_event_end, 4_000)
    assert %{539 => %{status: :success}} = public_events(zone)
  end

  describe "a quest that waits for the event (548, Bubble Blockade 8889)" do
    setup do
      MemoryStore.reset(7701)
      on_exit(fn -> MemoryStore.reset(7701) end)
      :ok
    end

    defp restarts?(d, quest?) do
      if quest? do
        {:ok, info} = BezgelorWorld.Quest.Info.get(8889)
        MemoryStore.save_quest(7701, %{id: 8889, state: 1, flags: 0, objectives: List.duplicate(0, length(info.objectives)), reset: nil})
      end

      zone = zone([d])
      _player = enter(zone, connection(), position: near(d.anchor), health: 100_000_000)
      await_packet(:server_public_event_start, 4_000)
      assert :ok = activity(zone, {:stop, 548, :failure})
      assert %{548 => %{status: :failure}} = public_events(zone)
      Process.sleep(2_500)
      match?(%{548 => %{status: :active}}, public_events(zone))
    end

    test "it starts again at once for the player who holds the quest" do
      assert restarts?(Definitions.get(548), true)
    end

    test "without the quest the event rests for its cooldown" do
      refute restarts?(Definitions.get(548), false)
    end
  end
end

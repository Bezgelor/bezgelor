defmodule BezgelorWorld.Spell.VoidHideTest.Driver do
  @moduledoc false
  use BezgelorWorld.Script

  # The script actions a test asks for.
  @impl true
  def on_signal(:act, actions, _ctx), do: actions
  def on_signal(_name, _data, _ctx), do: :ok

  # A unit that is used says so: it costs its user 7 health.
  @impl true
  def on_activate(player, _unit, _kind, _ctx), do: [{:hurt, player.guid, 7, nil}]
end

defmodule BezgelorWorld.Spell.VoidHideTest.Client do
  @moduledoc """
  A player's connection and client in one process: the zone's packets and messages go through the code of
  `BezgelorProtocol.Connection`, whose client is this process too (a connection without a socket). It keeps the
  creatures and vehicles the client has (created and not destroyed), and what it was sent and when.
  """
  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorProtocol.{Connection, CreatureView, Opcode}

  @view_messages [
    :forget_creature,
    :hide_creature,
    :hide_creature_later,
    :unhide_creature,
    :remember_creature
  ]

  def start({world, instance}, player_id, position) do
    guid = EntityId.player(player_id)

    session = %{
      world_id: world,
      instance_id: instance,
      entity_guid: guid,
      entity: %Entity{guid: guid, type: :player, position: position}
    }

    state = %Connection{connection_type: :world, state: :authenticated, session_data: session}

    spawn_link(fn ->
      %{state: %{state | client: self()}, units: MapSet.new()}
      |> Map.merge(%{log: [], portions: [], twice: [], wire: []})
      |> enter_map(position)
      |> loop()
    end)
  end

  @doc "The guids of the creatures the client has."
  def units(client), do: ask(client, :units)

  @doc "`{opcode, bytes, ms}` of each create and destroy of a creature, oldest first."
  def log(client), do: client |> ask(:log) |> Enum.reverse()

  @doc "How many creatures each answer of the zone brought into view since `forget_log/1`, oldest first."
  def portions(client), do: client |> ask(:portions) |> Enum.reverse()

  @doc "The creatures the client was sent although it had them."
  def twice(client), do: ask(client, :twice)
  def forget_log(client), do: ask(client, :forget_log)

  @doc "`{opcode's name, bytes}` of all the client was sent since `forget_log/1`, oldest first."
  def wire(client), do: client |> ask(:wire) |> Enum.reverse()

  @doc "The player moves (or is put) to `position`, as the movement and in-world teleport code have it."
  def move(client, position), do: ask(client, {:move, position})

  @doc "The player's client loads another map: nothing is left of the last one."
  def change_map(client, zone, position), do: ask(client, {:change_map, zone, position})

  defp ask(client, what) do
    ref = make_ref()
    send(client, {:ask, self(), ref, what})

    receive do
      {^ref, reply} -> reply
    after
      10_000 -> raise "the client does not answer"
    end
  end

  defp enter_map(%{state: state} = c, position) do
    {packets, session} =
      CreatureView.enter_world(state.session_data, state.session_data.world_id, position)

    c = %{c | state: %{state | session_data: session}, units: MapSet.new()}

    Enum.reduce(packets, c, fn {opcode, data}, c ->
      received(c, Opcode.to_integer(opcode), data)
    end)
  end

  defp loop(c) do
    receive do
      {:"$gen_cast", message} ->
        {:noreply, state} = Connection.handle_cast(message, c.state)
        loop(synced(c, state))

      {:server_message, _pid, opcode, data} ->
        loop(received(%{c | wire: [{opcode, data} | c.wire]}, opcode, data))

      :creature_view_portion = message ->
        {:noreply, state} = Connection.handle_info(message, c.state)
        loop(synced(c, state))

      {tag, _guid} = message when tag in @view_messages ->
        loop(message(c, message))

      {:ask, from, ref, what} ->
        {reply, c} = answer(c, what)
        send(from, {ref, reply})
        loop(c)

      _ ->
        loop(c)
    end
  end

  defp message(c, message) do
    {:noreply, state} = Connection.handle_info(message, c.state)
    %{c | state: state}
  end

  # What the view gained in one step: counted from the connection's own set, whenever the packets arrive.
  defp synced(c, state) do
    seen = fn state -> state.session_data[:visible_creatures] || MapSet.new() end

    case MapSet.size(MapSet.difference(seen.(state), seen.(c.state))) do
      0 -> %{c | state: state}
      n -> %{c | state: state, portions: [n | c.portions]}
    end
  end

  defp answer(c, :units), do: {c.units, c}
  defp answer(c, :portions), do: {c.portions, c}
  defp answer(c, :log), do: {c.log, c}
  defp answer(c, :twice), do: {c.twice, c}
  defp answer(c, :forget_log), do: {:ok, %{c | log: [], portions: [], wire: []}}

  defp answer(c, :wire) do
    {for({op, data} <- c.wire, {:ok, name} <- [Opcode.from_integer(op)], do: {name, data}), c}
  end

  defp answer(c, {:move, position}) do
    c = put_in(c.state.session_data.entity.position, position)
    {:ok, %{c | state: CreatureView.maybe_sync(c.state)}}
  end

  defp answer(c, {:change_map, {world, instance}, position}) do
    session = c.state.session_data
    CreatureView.clear(session)

    session =
      session
      |> Map.drop([:visible_creatures, :last_view_sync])
      |> Map.merge(%{world_id: world, instance_id: instance})
      |> put_in([:entity, Access.key(:position)], position)

    {:ok, enter_map(%{c | state: %{c.state | session_data: session}}, position)}
  end

  defp received(c, opcode, <<guid::little-32, _::bitstring>> = data) do
    cond do
      EntityId.type(guid) not in [:creature, :vehicle] ->
        c

      opcode == Opcode.to_integer(:server_entity_create) ->
        twice = if MapSet.member?(c.units, guid), do: [guid | c.twice], else: c.twice
        logged(%{c | units: MapSet.put(c.units, guid), twice: twice}, :create, data)

      opcode == Opcode.to_integer(:server_entity_destroy) ->
        logged(%{c | units: MapSet.delete(c.units, guid)}, :destroy, data)

      true ->
        c
    end
  end

  defp received(c, _opcode, _data), do: c

  defp logged(c, what, data),
    do: %{c | log: [{what, byte_size(data), System.monotonic_time(:millisecond)} | c.log]}
end

defmodule BezgelorWorld.Spell.VoidHideTest do
  @moduledoc """
  GitHub #1039: a player in Void Slip's Void does not see the creatures that are not there (`BezgelorWorld.Planes`),
  and has them all back however the Void ends: its time, death, another map, a teleport within the map, a lost
  connection. Nobody else's view changes, and the creatures go on with what they do.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.EntityId
  alias BezgelorProtocol.{CreatureView, ServerMessages}
  alias BezgelorWorld.{CreatureManager, Planes}
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Spell.VoidHideTest.Client
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.PlayerAuras

  @moduletag timeout: 180_000

  @spellslinger 7
  # Void Slip, tier 1 (3.5 s).
  @void_slip 58_428
  # "[Dungeon] Generic - Add Boss to Void": planes 5 and 5.
  @add_to_void 79_236
  @health 1_000_000
  @here {0.0, 0.0, 0.0}
  # A quest and the creature that gives it.
  @quest 6296
  @giver 27_755
  # A lift of Exo-Lab A37 and the client's spline it goes up and down.
  @lift 35_050
  @lift_spline 10_568
  @lift_at {-5_122.45, -1_147.0, 372.0}

  setup do
    {:ok, zone: new_zone()}
  end

  defp new_zone,
    do: start_zone(scripts: [{:map, :all, BezgelorWorld.Spell.VoidHideTest.Driver, nil}])

  defp act(zone, actions),
    do: :ok = trigger(zone, "Driver", :on_signal, [:act, List.wrap(actions)])

  # A neutral creature that stands there. (Nobody is told: it is there before the players, or the test says so.)
  defp npc(zone, position, spawn_def \\ %{}) do
    {:ok, guid} = CreatureManager.spawn_creature(1, position, zone)

    :ok =
      Instance.update_creature(zone, guid, fn c ->
        c
        |> Map.put(:spawn_position, position)
        |> Map.put(
          :spawn_def,
          Map.merge(%{faction1: 219, faction2: 219, entity_type: 0}, spawn_def)
        )
      end)

    guid
  end

  defp new_id, do: 83_000 + System.unique_integer([:positive])

  # A Spellslinger in the zone with its client.
  defp slinger(zone, opts \\ []) do
    id = Keyword.get_lazy(opts, :id, &new_id/0)
    position = Keyword.get(opts, :position, @here)
    client = Keyword.get_lazy(opts, :client, fn -> Client.start(zone, id, position) end)

    player =
      enter(zone, client,
        id: id,
        position: position,
        health: @health,
        luck: false,
        character:
          [class: @spellslinger, level: 12] |> Keyword.merge(Keyword.get(opts, :character, []))
      )

    # (the zone caps the health of `enter/3` at the character's own)
    :ok = Instance.update_entity(zone, player, &%{&1 | health: @health, max_health: @health})
    {player, client}
  end

  defp state({world, instance}),
    do: GenServer.call(Instance.via_tuple(world, instance), :get_state, 10_000)

  defp planes(zone, player), do: PlayerAuras.planes(state(zone).player_info[player])
  defp health(zone, player), do: state(zone).entities[player].health

  defp slip(zone, player) do
    Instance.cast_spell(zone, player, %{
      spell4_id: @void_slip,
      target_id: player,
      user_initiated: false
    })

    assert eventually(fn -> planes(zone, player) == {4, 4} end, 2_000), "not in the Void"
  end

  defp back(zone, player),
    do: assert(eventually(fn -> planes(zone, player) == {1, 1} end, 6_000), "still in the Void")

  defp has(client, guids, timeout \\ 2_000) do
    wanted = MapSet.new(guids)

    assert eventually(fn -> MapSet.equal?(Client.units(client), wanted) end, timeout),
           "the client has #{inspect(Enum.sort(Client.units(client)))}, not #{inspect(Enum.sort(wanted))}"
  end

  test "the creatures leave the view of the player in the Void, theirs alone, and come back", %{
    zone: zone
  } do
    units = for n <- 1..5, do: npc(zone, {n * 10.0, 0.0, 0.0})
    {player, client} = slinger(zone)
    {_mate, mates} = slinger(zone, position: {1.0, 0.0, 0.0})
    has(client, units)
    has(mates, units)

    slip(zone, player)
    has(client, [])
    assert planes(zone, player) == {4, 4}
    has(mates, units)

    # Moving about there brings none.
    Client.move(client, {9.0, 0.0, 0.0})
    assert Client.units(client) == MapSet.new()

    back(zone, player)
    has(client, units)
    assert Client.twice(client) == [] and Client.twice(mates) == []
    assert script_errors(zone) == []
  end

  test "one that appears meanwhile waits, one taken away meanwhile stays away", %{zone: zone} do
    [stays, taken, used] = for n <- 1..3, do: npc(zone, {n * 10.0, 0.0, 0.0})
    {player, client} = slinger(zone)
    # An opened cage: used up, and left standing before the player until they walk away.
    send(client, {:hide_creature_later, used})
    has(client, [stays, taken, used])

    slip(zone, player)
    has(client, [])

    # The zone tells everyone in range of a creature a script spawns: not this player.
    {_mate, mates} = slinger(zone, position: {1.0, 0.0, 0.0})
    act(zone, {:spawn, 11_441, {4.0, 0.0, 0.0}, tag: :late, faction: 219, keep_height: true})
    [late] = eventually(fn -> creatures_of(zone, 11_441, @here, 20.0) end, 2_000)
    late = late.entity.guid
    has(mates, [stays, taken, used, late])
    act(zone, {:hide_from, player, taken})
    assert planes(zone, player) == {4, 4}
    assert Client.units(client) == MapSet.new()

    back(zone, player)
    has(client, [stays, used, late])
    assert Client.twice(client) == []
  end

  # An opened cage and the like: used up, and left standing before the player until they walk away.
  describe "a used unit that still stands before the player is there again after the Void," do
    setup %{zone: zone} do
      [used, other] = for n <- 1..2, do: npc(zone, {n * 10.0, 0.0, 0.0})
      {player, client} = slinger(zone)
      has(client, [used, other])
      {:ok, player: player, client: client, used: used, units: [used, other]}
    end

    test "also when the view was asked for between the zone's Void and the word of it", %{
      zone: zone,
      player: player,
      client: client,
      used: used,
      units: units
    } do
      # The client is busy: its next question about the view waits, and behind it that the unit is used and the Void.
      :erlang.suspend_process(client)
      move = Task.async(fn -> Client.move(client, {9.0, 0.0, 0.0}) end)
      assert eventually(fn -> waits?(client, &match?({:ask, _, _, {:move, _}}, &1)) end, 2_000)
      send(client, {:hide_creature_later, used})
      slip(zone, player)
      assert eventually(fn -> waits?(client, &plane_message?(&1, 4)) end, 2_000)
      :erlang.resume_process(client)
      Task.await(move, 10_000)
      has(client, [])
      assert planes(zone, player) == {4, 4}

      back(zone, player)
      has(client, units)
      assert Client.twice(client) == []

      # (and once left behind it stays away, as before)
      Client.move(client, {600.0, 0.0, 0.0})
      has(client, [])
      Client.move(client, {9.0, 0.0, 0.0})
      has(client, units -- [used])
    end

    test "also when it was used up only then", %{
      zone: zone,
      player: player,
      client: client,
      used: used,
      units: units
    } do
      slip(zone, player)
      has(client, [])
      send(client, {:hide_creature_later, used})
      assert planes(zone, player) == {4, 4}
      back(zone, player)
      has(client, units)
    end

    test "also when the next Void begins before it is back", %{
      zone: zone,
      player: player,
      client: client,
      used: used,
      units: units
    } do
      send(client, {:hide_creature_later, used})
      slip(zone, player)
      has(client, [])

      # The client is busy while one Void ends and another begins.
      :erlang.suspend_process(client)
      back(zone, player)
      act(zone, {:reset_cooldowns, player})
      slip(zone, player)
      assert eventually(fn -> waits?(client, &plane_message?(&1, 4)) end, 2_000)
      :erlang.resume_process(client)
      assert Client.units(client) == MapSet.new()
      assert planes(zone, player) == {4, 4}

      back(zone, player)
      has(client, units)
    end
  end

  defp waits?(client, match?),
    do: client |> Process.info(:messages) |> elem(1) |> Enum.any?(match?)

  defp plane_message?({:"$gen_cast", {:send_packet, opcode, <<_, sees, _::binary>>}}, plane),
    do: opcode == :server_plane_visibility_spell_slinger_void and sees == plane

  defp plane_message?(_message, _plane), do: false

  test "a boss that is in the Void too stays, and so do a door and what belongs to a player", %{
    zone: zone
  } do
    id = new_id()
    ordinary = npc(zone, {5.0, 0.0, 0.0})
    boss = npc(zone, {10.0, 0.0, 0.0})
    door = npc(zone, {15.0, 0.0, 0.0}, %{entity_type: 4})
    floor = npc(zone, {20.0, 0.0, 0.0}, %{entity_type: 32})
    summoned = npc(zone, {25.0, 0.0, 0.0}, %{summon: EntityId.player(id)})
    {player, client} = slinger(zone, id: id)
    has(client, [ordinary, boss, door, floor, summoned])
    act(zone, {:apply_aura, boss, @add_to_void})

    assert eventually(
             fn -> Planes.of_creature(Instance.get_creature(zone, boss)) == {5, 5} end,
             2_000
           )

    slip(zone, player)
    has(client, [boss, door, floor, summoned])
    back(zone, player)
    has(client, [ordinary, boss, door, floor, summoned])
  end

  # A fence wall of the Grim Slave Pen: a player would walk through where the client no longer has it.
  test "a wall stays and can be used, while a creature beside it goes", %{zone: zone} do
    creature = npc(zone, {5.0, 0.0, 0.0})
    wall = npc(zone, {3.0, 0.0, 0.0})

    :ok =
      Instance.update_creature(zone, wall, fn c ->
        %{c | entity: %{c.entity | creature_id: 17_373}}
      end)

    {player, client} = slinger(zone)
    has(client, [creature, wall])
    slip(zone, player)
    has(client, [wall])

    Instance.entity_interact(zone, player, wall)
    assert eventually(fn -> health(zone, player) == @health - 7 end, 1_000)
    assert planes(zone, player) == {4, 4}

    back(zone, player)
    has(client, [creature, wall])
    assert Client.twice(client) == []
  end

  test "of two players in the Void side by side each has its own view back in its own time", %{
    zone: zone
  } do
    units = for n <- 1..3, do: npc(zone, {n * 10.0, 0.0, 0.0})
    {first, a} = slinger(zone)
    {second, b} = slinger(zone, position: {1.0, 0.0, 0.0})
    slip(zone, first)
    has(a, [])
    has(b, units)
    Process.sleep(1_500)
    slip(zone, second)
    has(b, [])

    back(zone, first)
    has(a, units, 1_000)
    assert planes(zone, second) == {4, 4}
    assert Client.units(b) == MapSet.new()
    back(zone, second)
    has(b, units)
  end

  # (the field a creature lays takes in only who has it in view, look by look: `Spell.Caster` `field_now/3`)
  test "a creature's field is not shown to a player in the Void", %{zone: zone} do
    creature = npc(zone, {5.0, 0.0, 0.0})
    {player, _client} = slinger(zone)
    {beside, _client} = slinger(zone)
    in_view = fn -> Instance.spell_world(state(zone)).in_view.(creature, {5.0, 0.0, 0.0}) end

    assert in_view.() == MapSet.new([player, beside])
    slip(zone, player)
    assert in_view.() == MapSet.new([beside])
    back(zone, player)
    assert in_view.() == MapSet.new([player, beside])
  end

  test "a unit that is not seen is not used either", %{zone: zone} do
    unit = npc(zone, {3.0, 0.0, 0.0})
    {player, client} = slinger(zone)
    slip(zone, player)
    has(client, [])

    Instance.entity_interact(zone, player, unit)
    Instance.activate_unit(zone, player, unit, :plain)
    assert planes(zone, player) == {4, 4}
    assert health(zone, player) == @health

    back(zone, player)
    Instance.entity_interact(zone, player, unit)
    assert eventually(fn -> health(zone, player) == @health - 7 end, 2_000)
    Instance.activate_unit(zone, player, unit, :plain)
    assert eventually(fn -> health(zone, player) == @health - 14 end, 2_000)
  end

  describe "what the player was in the middle of goes on:" do
    # (The client shows the offer until it is answered, whether or not it still has the giver.)
    test "a quest offer that is open is accepted, once", %{zone: zone} do
      giver = npc(zone, {3.0, 0.0, 0.0})
      :ok = Instance.update_creature(zone, giver, &put_in(&1.entity.creature_id, @giver))
      id = new_id()
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)
      {player, client} = slinger(zone, id: id, character: [race: 4])
      has(client, [giver])
      slip(zone, player)
      has(client, [])
      Bezgelor.Events.TestHelpers.subscribe([:quest_accepted])

      Instance.quest_accept(zone, player, @quest)
      Instance.quest_accept(zone, player, @quest)
      assert planes(zone, player) == {4, 4}
      assert_receive {:event, :quest_accepted, %{character_id: ^id, quest_id: @quest}}, 2_000
      refute_receive {:event, :quest_accepted, %{character_id: ^id}}, 300
      assert %{state: 1} = MemoryStore.dump(id).quests[@quest]

      back(zone, player)
      has(client, [giver])
      assert %{state: 1} = MemoryStore.dump(id).quests[@quest]
      assert Client.twice(client) == []
    end

    test "a lift carries the player who stands on it, and the client keeps it", %{zone: zone} do
      {x, y, z} = @lift_at

      act(
        zone,
        {:spawn, @lift, @lift_at,
         tag: :lift, entity_type: 11, keep_height: true, rail: {@lift_spline, :back_and_forth}}
      )

      lift =
        eventually(
          fn ->
            Enum.find_value(state(zone).zone_creatures.creatures, fn {guid, c} ->
              c.entity.creature_id == @lift && guid
            end)
          end,
          2_000
        )

      assert lift, "no lift"
      creature = npc(zone, {x + 8.0, y, z})
      {player, client} = slinger(zone, position: @lift_at)
      has(client, [lift, creature])
      Instance.player_platform(zone, player, lift)

      # (it stands for the first 2 s of its spline)
      lift_height = fn -> elem(state(zone).zone_creatures.creatures[lift].entity.position, 1) end
      assert eventually(fn -> lift_height.() > y + 0.1 end, 4_000), "the lift does not go"
      slip(zone, player)
      has(client, [lift])

      heights =
        for _ <- 1..8 do
          Process.sleep(250)
          now = state(zone)
          {px, py, pz} = now.entities[player].position
          {lx, ly, lz} = now.zone_creatures.creatures[lift].entity.position
          assert abs(px - lx) + abs(py - ly) + abs(pz - lz) < 3.0, "off the lift"
          py
        end

      assert planes(zone, player) == {4, 4}
      assert Enum.max(heights) - Enum.min(heights) > 1.0, "the lift stood still"
      assert Client.units(client) == MapSet.new([lift])

      back(zone, player)
      has(client, [lift, creature])
    end

    test "a lift that still stands carries the player off, who is in the Void when it goes", %{
      zone: zone
    } do
      {x, y, z} = @lift_at
      creature = npc(zone, {x + 8.0, y, z})
      {player, client} = slinger(zone, position: @lift_at)
      has(client, [creature])

      # (the lift comes last: it stands for the first 2 s of its spline)
      act(
        zone,
        {:spawn, @lift, @lift_at,
         tag: :lift, entity_type: 11, keep_height: true, rail: {@lift_spline, :back_and_forth}}
      )

      find = fn ->
        Enum.find_value(state(zone).zone_creatures.creatures, fn {guid, c} ->
          c.entity.creature_id == @lift && guid
        end)
      end

      lift = eventually(find, 1_000)
      assert lift, "no lift"
      Instance.player_platform(zone, player, lift)
      slip(zone, player)
      place = fn guid, now -> now.zone_creatures.creatures[guid].entity.position end
      assert_in_delta elem(place.(lift, state(zone)), 1), y, 0.1, "the lift had gone already"
      has(client, [lift])

      # It goes while the player is still in the Void, and takes them along.
      assert eventually(
               fn ->
                 now = state(zone)
                 {px, py, pz} = now.entities[player].position
                 {lx, ly, lz} = place.(lift, now)

                 PlayerAuras.planes(now.player_info[player]) == {4, 4} and py > y + 0.3 and
                   abs(px - lx) + abs(py - ly) + abs(pz - lz) < 3.0
               end,
               3_500
             ),
             "the lift did not take the player along in the Void: #{inspect(state(zone).entities[player].position)}"

      assert Client.units(client) == MapSet.new([lift])
      back(zone, player)
      has(client, [lift, creature])
    end

    test "a taxi boarded just after stays with its passenger, and lands", %{zone: zone} do
      creature = npc(zone, {5.0, 0.0, 0.0})
      {player, client} = slinger(zone)
      has(client, [creature])
      slip(zone, player)
      has(client, [])
      {:ok, taxi} = Instance.board_taxi(zone, player, BezgelorWorld.Taxi.vehicle(51))
      has(client, [taxi])
      assert planes(zone, player) == {4, 4}

      back(zone, player)
      has(client, [taxi, creature])
      assert %{guid: ^taxi, passenger: ^player} = state(zone).player_info[player].taxi

      :ok = Instance.land_taxi(zone, player, {10.0, 0.0, 0.0}, {0.0, 0.0, 0.0})
      has(client, [creature], 5_000)
      assert state(zone).player_info[player].taxi == nil
      assert Client.twice(client) == []
    end
  end

  describe "everything is there again, however the Void ends:" do
    setup %{zone: zone} do
      units = for n <- 1..3, do: npc(zone, {n * 10.0, 0.0, 0.0})
      id = new_id()
      {player, client} = slinger(zone, id: id)
      has(client, units)
      slip(zone, player)
      has(client, [])
      {:ok, id: id, player: player, client: client, units: units}
    end

    test "the player dies", %{zone: zone, player: player, client: client, units: units} do
      assert {:ok, :killed} = Instance.death_admin(zone, player, :kill)
      has(client, units, 1_500)
    end

    test "the player goes to another map", %{zone: zone, id: id, player: player, client: client} do
      next = new_zone()
      there = for n <- 1..3, do: npc(next, {n * 10.0, 0.0, 0.0})
      assert {:ok, _entity, _spell_state} = Instance.transfer_out(zone, player)
      Client.change_map(client, next, @here)
      slinger(next, id: id, client: client)
      has(client, there, 1_500)

      # (and goes on seeing what comes into view)
      far = npc(next, {250.0, 0.0, 0.0})
      Client.move(client, {60.0, 0.0, 0.0})
      has(client, [far | there])
    end

    test "the player is summoned to another place of the map", %{
      zone: zone,
      player: player,
      client: client
    } do
      there = for n <- 1..3, do: npc(zone, {1_000.0 + n * 10.0, 0.0, 0.0})
      Instance.player_relocated(zone, player, {1_000.0, 0.0, 0.0}, {0.0, 0.0, 0.0})
      Client.move(client, {1_000.0, 0.0, 0.0})
      if planes(zone, player) == {4, 4}, do: assert(Client.units(client) == MapSet.new())

      back(zone, player)
      has(client, there)
    end

    test "the connection is lost", %{
      zone: zone,
      id: id,
      player: player,
      client: client,
      units: units
    } do
      Process.unlink(client)
      Process.exit(client, :kill)
      assert eventually(fn -> not is_map_key(state(zone).player_info, player) end, 3_000)

      {^player, client} = slinger(zone, id: id)
      has(client, units, 1_500)
      assert planes(zone, player) == {1, 1}
    end
  end

  describe "a creature that fights the group meanwhile" do
    # "EverstarGrove - Bee Attack": damage to its target every 500 ms for 6 s.
    @sting 45_211
    # "Spines of Shezka": a 1 s cast with a 4 m circle.
    @spines 29_862
    # "Flamethrower": the cone a Fire Totem of the Protogames holds on.
    @flamethrower 76_209

    setup %{zone: zone} do
      # (level 10 against 1,000,000 health on either side: nobody dies)
      act(
        zone,
        {:spawn, 11_441, {3.0, 0.0, 0.0},
         tag: :fighter, faction: 170, level: 10, keep_height: true}
      )

      [creature] = eventually(fn -> creatures_of(zone, 11_441, @here, 20.0) end, 2_000)
      fighter = creature.entity.guid

      :ok =
        Instance.update_creature(zone, fighter, fn c ->
          %{c | entity: %{c.entity | health: @health, max_health: @health}}
        end)

      calm = npc(zone, {20.0, 0.0, 0.0})
      {player, client} = slinger(zone)
      {mate, _mates} = slinger(zone, position: {1.0, 0.0, 0.0})
      has(client, [fighter, calm])
      for guid <- [player, mate], do: Instance.creature_enter_combat(zone, fighter, guid)
      {:ok, fighter: fighter, calm: calm, player: player, client: client, mate: mate}
    end

    test "comes back fighting: its target, and what the others have put on it", %{
      zone: zone,
      fighter: fighter,
      calm: calm,
      player: player,
      client: client,
      mate: mate
    } do
      slip(zone, player)
      has(client, [])
      Client.forget_log(client)
      target = fn -> Map.get(Instance.get_creature(zone, fighter), :announced_target) end
      assert eventually(fn -> target.() == mate end, 1_500)
      Process.sleep(1_000)

      Instance.cast_spell(zone, mate, %{
        spell4_id: @sting,
        target_id: fighter,
        user_initiated: false
      })

      sting = fn ->
        Enum.find(
          Map.values(Instance.get_creature(zone, fighter)[:auras] || %{}),
          &(&1.spell4_id == @sting)
        )
      end

      assert %{cast_id: cast} = eventually(sting, 1_500)

      # Crowd control took one of the other's two points of interrupt armor.
      :ok =
        Instance.update_creature(zone, calm, fn c ->
          c
          |> Map.put(:interrupt_armor, 1)
          |> put_in([:spawn_def, :stat_overrides], [%{stat_id: 21, value: 2.0}])
        end)

      assert planes(zone, player) == {4, 4}

      back(zone, player)
      has(client, [fighter, calm])

      told =
        eventually(
          fn ->
            told = client |> Client.wire() |> Enum.drop_while(&(not create_of?(&1, fighter)))
            if Enum.any?(told, &match?({:server_spell_list, _}, &1)), do: told
          end,
          1_000
        )

      assert told, "no effects with the creature"
      read = for {name, data} <- told, do: {name, ServerMessages.decode(name, data)}
      assert {:server_unit_entered_combat, %{unit_id: fighter, in_combat: true}} in read
      assert {:server_entity_target_unit, %{unit_id: fighter, target_id: mate}} in read
      assert Enum.any?(read, &match?({:server_entity_command, %{guid: ^fighter}}, &1))

      # The mate's cast with the creature as the unit it is on, its spell's id in the 18 bits that follow.
      {_, list} = List.keyfind(told, :server_spell_list, 0)

      assert <<1::little-32, ^mate::little-32, ^fighter::little-32, ^cast::little-32,
               @sting::little-16, _::binary>> = list

      assert {:server_entity_stat_update_integer, %{unit_id: calm, stat: 21, value: 1}} in read

      # One that does not fight comes as before.
      refute Enum.any?(read, &match?({:server_unit_entered_combat, %{unit_id: ^calm}}, &1))
      assert script_errors(zone) == []
    end

    test "one cast on several units is told once, after the last create, with every unit that holds it",
         %{
           zone: zone,
           fighter: fighter,
           calm: calm,
           player: player,
           client: client,
           mate: mate
         } do
      slip(zone, player)
      has(client, [])
      Client.forget_log(client)

      # The mate's cast on the fighter, put on the other creature and on the mate as well, for 10 s longer.
      Instance.cast_spell(zone, mate, %{
        spell4_id: @sting,
        target_id: fighter,
        user_initiated: false
      })

      auras = fn -> Map.values(Instance.get_creature(zone, fighter)[:auras] || %{}) end
      sting = eventually(fn -> Enum.find(auras.(), &(&1.spell4_id == @sting)) end, 1_500)
      assert %{cast_id: cast} = sting

      with_sting = fn holder, n ->
        id = sting.effect_unique_id + n
        aura = %{sting | effect_unique_id: id, expires_at: sting.expires_at + 10_000}
        Map.put(holder, :auras, Map.put(holder[:auras] || %{}, id, aura))
      end

      :ok = Instance.update_creature(zone, fighter, &with_sting.(&1, 0))
      :ok = Instance.update_creature(zone, calm, &with_sting.(&1, 1_000_001))
      {world, instance} = zone

      :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
        update_in(state.player_info[mate], &with_sting.(&1, 1_000_002))
      end)

      everyone = Enum.sort([fighter, calm, mate])

      holders = fn data ->
        for %{server_unique_id: ^cast, targets: targets} <- SpellPacketDecode.spell_list(data),
            do: targets |> Enum.map(& &1.unit_id) |> Enum.sort()
      end

      back(zone, player)
      has(client, [fighter, calm])
      lists = fn -> for {:server_spell_list, data} <- Client.wire(client), do: holders.(data) end
      assert eventually(fn -> lists.() != [] end, 1_000), "no effects with the creatures"
      assert lists.() == [[everyone]]

      names = client |> Client.wire() |> Enum.map(&elem(&1, 0))
      refute :server_entity_create in Enum.drop_while(names, &(&1 != :server_spell_list))

      # A client that has the fighter already and gets the other creature: the fighter is named with it.
      {[{^calm, view}], []} =
        Instance.view_diff(
          zone,
          @here,
          200.0,
          220.0,
          MapSet.new([fighter]),
          MapSet.new(),
          mate,
          60
        )

      assert [{:server_spell_list, data}] = view.effects_list
      assert holders.(data) == [everyone]
      assert script_errors(zone) == []
    end

    test "is seen with the cast it is in the middle of, and not with one that is over", %{
      zone: zone,
      fighter: fighter,
      player: player
    } do
      {portion, _ms} = CreatureView.portion()

      # The spells of the ServerSpellStarts a viewer gets with the creature.
      starts = fn limit ->
        {entering, []} =
          Instance.view_diff(zone, @here, 200.0, 220.0, MapSet.new(), MapSet.new(), player, limit)

        {_, unit} = List.keyfind(entering, fighter, 0)

        for {:server_spell_start, data} <- Map.get(unit, :catch_up_after, []),
            do: ServerMessages.decode(:server_spell_start, data)
      end

      act(zone, {:auto_attack, fighter, false})
      act(zone, {:cast, fighter, @spines, :self})
      spines = &Enum.find(&1, fn start -> start.spell4_id == @spines end)

      assert %{caster_id: ^fighter, telegraphs: [_ | _]} =
               eventually(fn -> spines.(starts.(portion)) end, 800)

      # (a viewer who is not out of the Void is not told: as before)
      refute spines.(starts.(nil))

      assert eventually(fn -> spines.(starts.(portion)) == nil end, 3_000),
             "still shown after its end"

      assert script_errors(zone) == []
    end

    # (a cast it holds on is shown to every latecomer, `Spell.Caster.held_view/1`: not once more with the fight)
    test "a cast it holds on is shown once", %{zone: zone, fighter: fighter, player: player} do
      {portion, _ms} = CreatureView.portion()

      shown = fn limit ->
        {entering, []} =
          Instance.view_diff(zone, @here, 200.0, 220.0, MapSet.new(), MapSet.new(), player, limit)

        {_, unit} = List.keyfind(entering, fighter, 0)

        for {:server_spell_start, data} <- CreatureView.packets_for(unit),
            %{spell4_id: @flamethrower} <- [ServerMessages.decode(:server_spell_start, data)],
            do: :start
      end

      act(zone, {:auto_attack, fighter, false})
      act(zone, {:cast, fighter, @flamethrower, nil, [repeat_ms: 500]})
      assert eventually(fn -> shown.(nil) == [:start] end, 1_500)

      # (before its first execution and after it)
      for _ <- 1..4 do
        assert shown.(portion) == [:start]
        Process.sleep(250)
      end

      assert script_errors(zone) == []
    end
  end

  defp create_of?({:server_entity_create, <<guid::little-32, _::bitstring>>}, guid), do: true
  defp create_of?(_message, _guid), do: false

  test "a creature on its way goes on while the only player near it does not see it", %{
    zone: zone
  } do
    {player, client} = slinger(zone)
    way = [{5.0, 0.0, 5.0}, {5.0, 0.0, 45.0}]

    act(zone, [
      {:spawn, 11_441, hd(way), tag: :walker, faction: 219, keep_height: true},
      {:patrol, {:spawned, :walker}, way, %{speed: 4.0, mode: :one_shot}}
    ])

    [walker] = eventually(fn -> creatures_of(zone, 11_441, @here, 60.0) end, 2_000)
    walker = walker.entity.guid
    has(client, [walker])

    slip(zone, player)
    has(client, [])
    {_, _, from} = Instance.get_creature(zone, walker).entity.position
    Process.sleep(2_000)
    assert planes(zone, player) == {4, 4}
    {_, _, to} = Instance.get_creature(zone, walker).entity.position
    assert to - from > 4.0, "it stood still (#{from} to #{to})"

    back(zone, player)
    has(client, [walker])
  end

  test "many come back in portions, the nearest first, each once", %{zone: zone} do
    {portion, _ms} = CreatureView.portion()
    count = 2 * portion + 10
    units = for n <- 1..count, do: npc(zone, {n * 1.0, 0.0, 0.0})
    {player, client} = slinger(zone)
    has(client, units)
    slip(zone, player)
    has(client, [])
    Client.forget_log(client)

    # (the first portion is the nearest, whatever the zone's order)
    {entering, []} =
      Instance.view_diff(
        zone,
        @here,
        200.0,
        220.0,
        MapSet.new(),
        MapSet.new(),
        EntityId.player(1),
        portion
      )

    assert Enum.map(entering, &elem(&1, 0)) == Enum.take(units, portion)

    back(zone, player)
    has(client, units, 3_000)
    assert Client.twice(client) == []
    assert Client.portions(client) == [portion, portion, 10]
  end

  test "a portion is full although units beside the player are kept from them", %{zone: zone} do
    {portion, _ms} = CreatureView.portion()
    units = for n <- 1..(portion + 10), do: npc(zone, {n * 1.0, 0.0, 0.0})
    {kept, rest} = Enum.split(units, 5)

    # (units a live event that is off leaves for its hand-ins, which this viewer has none of)
    {world, instance} = zone

    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      Map.put(state, :event_hand_ins, Map.new(kept, &{&1, []}))
    end)

    {entering, []} =
      Instance.view_diff(
        zone,
        @here,
        200.0,
        220.0,
        MapSet.new(),
        MapSet.new(),
        EntityId.player(1),
        portion
      )

    assert Enum.map(entering, &elem(&1, 0)) == Enum.take(rest, portion)
  end

  test "a creature the zone tells of while the view is asked for is created once", %{zone: zone} do
    stays = npc(zone, {5.0, 0.0, 0.0})
    {_player, client} = slinger(zone)
    has(client, [stays])

    # The client is busy: its next question about the view waits, and behind it the word of a new creature.
    :erlang.suspend_process(client)
    waiting = fn -> elem(Process.info(client, :message_queue_len), 1) end
    before = waiting.()
    move = Task.async(fn -> Client.move(client, {12.0, 0.0, 0.0}) end)
    assert eventually(fn -> waiting.() > before end, 2_000)

    act(zone, {:spawn, 11_441, {4.0, 0.0, 0.0}, tag: :late, faction: 219, keep_height: true})
    [late] = eventually(fn -> creatures_of(zone, 11_441, @here, 20.0) end, 2_000)
    late = late.entity.guid

    assert eventually(
             fn ->
               {:remember_creature, late} in elem(Process.info(client, :messages), 1)
             end,
             2_000
           )

    :erlang.resume_process(client)
    Task.await(move, 10_000)

    has(client, [stays, late])
    assert Client.twice(client) == []
  end

  # What the hide and the return cost on a real map: Levian Bay (1387) where most units stand within a player's view
  # (343 captured ones within 200 m). It prints the times and sizes; asserted is only that the view comes back whole.
  # On demand: `mix test test/spell/void_hide_test.exs --only slow`.
  @tag :slow
  @tag timeout: 300_000
  test "the cost at a crowded place of Levian Bay" do
    zone =
      start_zone(
        world_id: 1387,
        instance_id: 830_000 + System.unique_integer([:positive]),
        scripts: [{:map, :all, BezgelorWorld.Spell.VoidHideTest.Driver, nil}],
        load_timeout: 240_000
      )

    at = {-2676.925, -1024.98, -5884.527}
    {portion, _ms} = CreatureView.portion()
    {player, client} = slinger(zone, position: at)
    # (the player's own gates and the entry's packets have settled)
    Process.sleep(1_000)
    before = Client.units(client)
    assert MapSet.size(before) >= 250, "#{MapSet.size(before)} units in view"

    ask = fn known, limit ->
      Instance.view_diff(zone, at, 200.0, 220.0, known, MapSet.new(), player, limit)
    end

    none = MapSet.new()
    {all, _} = ask.(none, nil)
    whole = cost(zone, fn -> ask.(none, nil) end)
    part = cost(zone, fn -> ask.(none, portion) end)
    idle = cost(zone, fn -> ask.(before, nil) end)
    bytes = for {_, unit} <- all, {_, data} <- CreatureView.packets_for(unit), do: byte_size(data)

    Client.forget_log(client)
    slip(zone, player)

    assert eventually(
             fn -> MapSet.disjoint?(Client.units(client), hideable(zone, before)) end,
             2_000
           )

    assert planes(zone, player) == {4, 4}
    hide = cost(zone, fn -> ask.(before, portion) end)
    hidden = Client.log(client)
    Client.forget_log(client)

    back(zone, player)
    # (One at the edge may have walked out of range meanwhile, or died.)
    missing = fn ->
      for guid <- MapSet.difference(before, Client.units(client)),
          %{entity: %{position: p}} <- [Instance.get_creature(zone, guid)],
          distance(p, at) < 190.0,
          do: guid
    end

    assert eventually(fn -> missing.() == [] end, 5_000), "missing: #{inspect(missing.())}"
    assert Client.twice(client) == []
    returned = Client.portions(client)
    creates = for {:create, _bytes, at} <- Client.log(client), do: at
    {first, last} = Enum.min_max(creates)

    IO.puts("""

    [Void cost] #{MapSet.size(before)} units in view at #{inspect(at)} of world 1387
      zone, one view question (median of 20: time the asker waits, work of the zone): nothing new #{inspect(idle)}, \
    hide all #{inspect(hide)}, bring all at once #{inspect(whole)}, bring #{portion} #{inspect(part)}
      client: #{length(hidden)} messages, #{hidden |> Enum.map(&elem(&1, 1)) |> Enum.sum()} bytes to hide; \
    all at once #{length(bytes)} messages, #{Enum.sum(bytes)} bytes to bring back
      came back in portions of #{inspect(returned)} over #{last - first} ms
    """)

    assert Enum.max(returned) <= portion
  end

  defp hideable(zone, guids) do
    MapSet.reject(guids, fn guid ->
      unit = Instance.get_creature(zone, guid)
      unit == nil or Planes.sees?({4, 4}, Planes.of_creature(unit))
    end)
  end

  # The median time of a question, as the asker waits for it and as the zone's process is at work on it.
  defp cost({world, instance}, ask) do
    pid = GenServer.whereis(Instance.via_tuple(world, instance))

    {asked, work} =
      1..20
      |> Enum.map(fn _ ->
        {:reductions, before} = Process.info(pid, :reductions)
        {us, _} = :timer.tc(ask)
        {:reductions, later} = Process.info(pid, :reductions)
        {us, later - before}
      end)
      |> Enum.unzip()

    %{us: median(asked), reductions: median(work)}
  end

  defp median(values), do: values |> Enum.sort() |> Enum.at(div(length(values), 2))

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)
end

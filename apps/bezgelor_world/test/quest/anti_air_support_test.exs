defmodule BezgelorWorld.Quest.AntiAirSupportTest do
  @moduledoc """
  "Anti-Air Support" (Quest2 4761, Galeras) and the mortar strike before it (4759, step 6575): the scene the players of
  production report 3109 missed. `BezgelorWorld.Scripts.AntiAirSupport` runs it as two recordings of the live game show it.
  """
  use BezgelorWorld.ScriptCase, async: false

  # The first load of world 51 on a loaded machine (`load_timeout`), and a ship's round of 32 s.
  @moduletag timeout: 300_000

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Quest.{Info, MemoryStore}
  alias BezgelorWorld.Scripts.AntiAirSupport
  alias BezgelorWorld.Zone.Creatures

  @support 4759
  @quest 4761
  @bronson 19_654
  @bronson_at {4587.391, -794.392, -2466.042}
  # On the wall, 16 m from him, and beside him.
  @away {4589.3, -793.9, -2450.0}
  @beside {4588.5, -793.9, -2457.0}
  @console 19_709
  @before 21_012
  @after_gun 22_308
  @gun_at {4598.11, -793.98, -2470.09}
  @ship 20_431
  @mortar 35_698
  @shell 38_231
  @flak 28_712

  setup do
    id = 87_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: 51,
        instance_id: 877_000 + System.unique_integer([:positive]),
        load_timeout: 240_000,
        scripts: [
          {:map, :all, AntiAirSupport, nil},
          {:creature, [@bronson], AntiAirSupport.Strike, nil},
          {:creature, [@ship], AntiAirSupport.Attackship, nil}
        ]
      )

    {:ok, id: id, zone: zone}
  end

  describe "the mortar strike" do
    test "falls as the player comes up to Bronson, and does the step", %{id: id, zone: zone} do
      save(id, @support, 1, [1, 1, 0, 0])
      # (`luck: false`: no roll lets the player dodge the shell)
      guid =
        enter(zone, connection(), id: id, position: @away, character: [level: 15], luck: false)

      Process.sleep(600)
      assert casts(zone, @shell) == 0, "nothing falls while the player is away"

      step(zone, guid, @beside)
      whole = health(zone, guid)
      # ServerSpellStart: the circle. The player stays in it, and the shell takes health.
      await_spell_start([@shell])
      assert [%{}] = creatures_of(zone, @mortar, @bronson_at, 2.0)
      assert objectives(id, @support) == [1, 1, 0, 0]

      assert eventually(fn -> objectives(id, @support) == [1, 1, 1, 0] end, 6_000)
      assert {:timer, :hit, 3_265} in Enum.map(actions(zone), &elem(&1, 1))
      assert_action(zone, {:say, _, {:text_id, 165_401}}, 500)
      assert eventually(fn -> health(zone, guid) < whole end, 1_000), inspect(whole)

      assert eventually(fn -> creatures_of(zone, @mortar, @bronson_at, 2.0) == [] end, 12_000)
      step(zone, guid, @away)
      Process.sleep(600)
      step(zone, guid, @beside)
      Process.sleep(600)
      assert casts(zone, @shell) == 1, "once the step is done nothing falls"
      assert script_errors(zone) == []
    end

    test "waits for the step, and one shell serves two players", %{id: id, zone: zone} do
      save(id, @support, 1, [1, 0, 0, 0])
      come(zone, id, @beside)
      Process.sleep(600)
      assert casts(zone, @shell) == 0, "the gate and the generator come first"

      [first, second] = for _ <- 1..2, do: another()
      for player <- [first, second], do: save(player, @support, 1, [1, 1, 0, 0])
      come(zone, first, @beside)
      assert_action(zone, {:cast, {:spawned, :mortar}, @shell, _}, 2_000)
      come(zone, second, @beside)

      for player <- [first, second],
          do: assert(eventually(fn -> objectives(player, @support) == [1, 1, 1, 0] end, 6_000))

      assert casts(zone, @shell) == 1
      assert objectives(id, @support) == [1, 0, 0, 0]
    end
  end

  describe "who does not live to see the hit" do
    test "a dead player has to come again, and a shell falls again", %{id: id, zone: zone} do
      save(id, @support, 1, [1, 1, 0, 0])
      guid = come(zone, id, @beside)
      assert_action(zone, {:cast, {:spawned, :mortar}, @shell, _}, 2_000)
      health(zone, guid, 0)
      assert eventually(fn -> under_fire(zone) == MapSet.new() end, 6_000)
      assert objectives(id, @support) == [1, 1, 0, 0]

      step(zone, guid, @away)
      Process.sleep(600)
      health(zone, guid, 1_000)
      step(zone, guid, @beside)
      assert eventually(fn -> objectives(id, @support) == [1, 1, 1, 0] end, 8_000)
      assert script_errors(zone) == []
    end
  end

  describe "the console" do
    test "the panel comes with the use, the quest is achieved two seconds later", %{
      id: id,
      zone: zone
    } do
      save(id, @quest, 1, [0, 0])
      guid = come(zone, id, @beside)
      [before] = creatures_of(zone, @before, @gun_at, 1.0)
      [later] = creatures_of(zone, @after_gun, @gun_at, 1.0)
      assert later.entity.guid in unseen(zone, guid)
      refute before.entity.guid in unseen(zone, guid)

      arm(zone, guid)
      assert_receive {:sent, :server_story_panel_custom_show, _, _}, 5_000
      assert objectives(id, @quest) == [1, 0], "the hidden step does not come with the use"
      refute before.entity.guid in unseen(zone, guid)

      assert eventually(fn -> objectives(id, @quest) == [1, 1] end, 4_000)
      log = Instance.scripts(zone, :log)
      [armed] = for %{action: {:timer, {:online, ^guid}, 2_000}, at: at} <- log, do: at
      [online] = for %{action: {:advance_objective, ^guid, 7821, 1}, at: at} <- log, do: at
      assert_in_delta online - armed, 2_000, 500
      assert quest(id, @quest)[:state] == 2

      assert eventually(fn -> before.entity.guid in unseen(zone, guid) end, 2_000)
      refute later.entity.guid in unseen(zone, guid)
    end

    test "each player arms it for themselves", %{id: id, zone: zone} do
      other = another()
      for player <- [id, other], do: save(player, @quest, 1, [0, 0])
      one = come(zone, id, @beside)
      two = come(zone, other, @beside)

      arm(zone, one)
      assert eventually(fn -> objectives(id, @quest) == [1, 1] end, 5_000)
      assert objectives(other, @quest) == [0, 0]
      arm(zone, two)
      assert eventually(fn -> objectives(other, @quest) == [1, 1] end, 5_000)
    end

    test "who leaves between the two steps has the quest achieved on coming back", %{
      id: id,
      zone: zone
    } do
      save(id, @quest, 1, [0, 0])
      guid = come(zone, id, @beside)
      arm(zone, guid)
      assert eventually(fn -> objectives(id, @quest) == [1, 0] end, 5_000)
      Instance.leave(zone, guid)
      Process.sleep(2_500)
      assert objectives(id, @quest) == [1, 0]

      come(zone, id, @away)
      assert eventually(fn -> objectives(id, @quest) == [1, 1] end, 5_000)
      assert script_errors(zone) == []
    end

    test "the hidden step is the script's, so it does not finish by itself" do
      {:ok, info} = Info.get(@quest)
      assert [_, hidden] = info.objectives
      assert Info.hidden?(hidden)
      refute Info.undriven?(hidden)
    end
  end

  describe "the cannon" do
    test "fires six shots at a passing ship, which burns, for who has done the quest", %{
      id: id,
      zone: zone
    } do
      save(id, @quest, 3, [1, 1])
      conn = connection()
      enter(zone, conn, id: id, position: @beside, character: [level: 15])
      other = another()
      save(other, @quest, 1, [0, 0])
      {:ok, heard} = Agent.start_link(fn -> [] end)
      listener = spawn_link(fn -> listen(heard) end)
      enter(zone, listener, id: other, position: @beside, character: [level: 15])
      # Neither moves again: the zone sends them the ship all the same.
      assert [_, _] =
               for(
                 %{spawn_def: %{far_view: true}} = s <-
                   creatures_of(zone, @ship, @gun_at, 20_000.0),
                 do: s
               )

      # A pass that begins after both are there: each of the two rounds has its mark once in 32 s.
      entered = System.system_time(:millisecond)
      log = fn -> zone |> Instance.scripts(:log) |> Enum.filter(&(&1.at >= entered)) end

      begun = fn ->
        for %{action: {:timer, {:shot, 1}, 200}, key: {:creature, ship, _}} <- log.(), do: ship
      end

      assert eventually(fn -> begun.() != [] end, 45_000)
      ship = List.last(begun.())
      assert %{entity: %{creature_id: @ship}} = Instance.get_creature(zone, ship)

      # Of the far one the flames come with the second shot: the client has it from the first on.
      assert await_effects(ship, 11_606, 5_000) == [11_606, 11_607, 11_608]
      assert await_effects(ship, 10_973, 3_000) == [10_973]
      assert conn in CreatureViewers.viewers(ship)
      assert listener in CreatureViewers.viewers(ship), "the ships are there for everybody"

      # It turns after the ship, level on its mount.
      {_, level, _} = @gun_at
      assert Enum.any?(log.(), &match?(%{action: {:face, _, {_, ^level, _}, 700}}, &1))

      shots = fn -> for %{action: {:cast, _, @flak, ^ship}, at: at} <- log.(), do: at end
      assert eventually(fn -> length(shots.()) >= 6 end, 8_000)
      Process.sleep(1_500)
      times = Enum.sort(shots.())
      assert length(times) == 6

      for [a, b] <- Enum.chunk_every(times, 2, 1, :discard),
          do: assert_in_delta(b - a, 1_000, 300)

      # The other player, who has not done the quest, sees the ship's own guns and nothing of the cannon's work.
      theirs = for {^ship, effect} <- Agent.get(heard, & &1), do: effect
      assert Enum.sort(theirs) == [11_570, 11_571]
      assert script_errors(zone) == []
    end

    test "of two ships that come past together it stays with the one it fired at", %{
      id: id,
      zone: zone
    } do
      save(id, @quest, 3, [1, 1])
      come(zone, id, @beside)
      [one, two] = for s <- creatures_of(zone, @ship, @gun_at, 20_000.0), do: s.entity.guid
      # (their own passes wait meanwhile)
      for %{name: "Attackship", id: script} <- script_list(zone), do: hold_timers(zone, script, 0)
      targets = fn -> for {_, {:cast, _, @flak, ship}} <- actions(zone), do: ship end
      before = length(targets.())

      trigger(zone, "AntiAirSupport", :on_signal, [:aim, {one, 1}])
      trigger(zone, "AntiAirSupport", :on_signal, [:aim, {two, 1}])
      trigger(zone, "AntiAirSupport", :on_signal, [:aim, {one, 2}])
      assert eventually(fn -> length(targets.()) >= before + 2 end, 1_000)
      assert Enum.drop(targets.(), before) == [one, one]

      # Free again a while after the last shot.
      Process.sleep(1_700)
      trigger(zone, "AntiAirSupport", :on_signal, [:aim, {two, 2}])
      assert eventually(fn -> List.last(targets.()) == two end, 1_000)
    end

    test "its shots are casts the client sees", %{id: id, zone: zone} do
      save(id, @quest, 2, [1, 1])
      conn = connection()
      enter(zone, conn, id: id, position: @beside, character: [level: 15])
      [gun] = creatures_of(zone, @after_gun, @gun_at, 1.0)
      CreatureViewers.add(gun.entity.guid, conn)
      trigger(zone, "Attackship", :on_timer, [{:shot, 1}, nil])
      await_spell_start([@flak])
      assert script_errors(zone) == []
    end

    test "a ship that was shot down flies again, with nobody near the start of its round" do
      {:ok, %{creature_spawns: spawns}} = BezgelorData.Store.get_creature_spawns(51)
      spawn = Enum.find(spawns, &(&1.creature_id == @ship))
      [x, y, z] = spawn.position
      {:ok, config} = BezgelorData.Store.find_entity_spline(51, @ship, {x, y, z})

      {1, cs} =
        Creatures.load_spawns(Creatures.new(51), spawns: [Map.put(spawn, :spline_config, config)])

      [ship] = Creatures.list(cs)
      now = System.monotonic_time(:millisecond)
      assert {_, _} = BezgelorCore.AI.spline_progress(ship.ai, now)

      dead = put_in(ship.ai, %{ship.ai | state: :dead, movement_start_time: nil})
      cs = %{cs | creatures: %{ship.entity.guid => dead}}
      [back] = cs |> Creatures.respawn(ship.entity.guid) |> Creatures.list()
      assert {_, _} = BezgelorCore.AI.spline_progress(back.ai, now + 1_000)
    end

    test "rests while nobody near has done the quest", %{id: id, zone: zone} do
      save(id, @quest, 1, [0, 0])
      come(zone, id, @beside)
      trigger(zone, "Attackship", :on_timer, [:in_sight, nil])
      Process.sleep(1_500)
      assert casts(zone, @flak) == 0
    end
  end

  test "the scripts are bound" do
    registry = BezgelorWorld.Script.Registry
    assert {AntiAirSupport, nil} in registry.lookup(:map, 51)
    assert [{AntiAirSupport.Strike, _}] = registry.lookup(:creature, @bronson)
    assert [{AntiAirSupport.Attackship, _}] = registry.lookup(:creature, @ship)
    assert registry.owned_objective?(7821)
  end

  # -- helpers -------------------------------------------------------------------------------------

  defp another do
    id = 88_000 + System.unique_integer([:positive])
    on_exit(fn -> MemoryStore.reset(id) end)
    id
  end

  defp save(id, quest, state, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: quest,
        state: state,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  defp come(zone, id, position),
    do: enter(zone, connection(), id: id, position: position, character: [level: 15])

  defp step(zone, guid, position), do: Instance.player_moved(zone, guid, position, nil)

  defp health({world_id, instance_id}, guid, health) do
    :sys.replace_state(Instance.via_tuple(world_id, instance_id), fn state ->
      put_in(state.entities[guid].health, health)
    end)
  end

  defp health({world_id, instance_id}, guid),
    do: :sys.get_state(Instance.via_tuple(world_id, instance_id)).entities[guid].health

  defp under_fire(zone) do
    %{under_fire: players} = script_state(zone, "Strike")
    players
  end

  defp arm(zone, guid) do
    [console] = creatures_of(zone, @console, @bronson_at, 5.0)
    Instance.activate_unit(zone, guid, console.entity.guid)
  end

  defp quest(id, quest), do: id |> MemoryStore.dump() |> get_in([:quests, quest]) || %{}
  defp objectives(id, quest), do: quest(id, quest)[:objectives]

  # The units kept from a player by their quest log.
  defp unseen({world_id, instance_id}, guid) do
    state = :sys.get_state(Instance.via_tuple(world_id, instance_id))
    Map.get(state.player_info[guid], :gated_units) || MapSet.new()
  end

  # ServerSpellVisualListAdd: each effect's unit and VisualEffect (then two rows of 17 bits, one of 32 and a position).
  defp effects(data) do
    {:ok, count, reader} = PacketReader.read_uint32(PacketReader.new(data))

    {found, _} =
      Enum.map_reduce(1..count//1, reader, fn _, reader ->
        {:ok, _handle, reader} = PacketReader.read_bits(reader, 32)
        {:ok, unit, reader} = PacketReader.read_bits(reader, 32)
        {:ok, effect, reader} = PacketReader.read_bits(reader, 17)
        {:ok, _, reader} = PacketReader.read_bits(reader, 34)
        {:ok, _, reader} = PacketReader.read_bits(reader, 64)
        {:ok, _, reader} = PacketReader.read_bits(reader, 64)
        {{unit, effect}, reader}
      end)

    found
  end

  # The effects of the next packet that puts VisualEffect `first` on `ship`.
  defp await_effects(ship, first, timeout) do
    deadline = System.monotonic_time(:millisecond) + timeout
    await_effects_until(ship, first, deadline)
  end

  defp await_effects_until(ship, first, deadline) do
    receive do
      {:sent, :server_spell_visual_list_add, data, _} ->
        case effects(data) do
          [{^ship, ^first} | _] = found -> Enum.map(found, &elem(&1, 1))
          _ -> await_effects_until(ship, first, deadline)
        end
    after
      max(deadline - System.monotonic_time(:millisecond), 0) ->
        flunk("no VisualEffect #{first} on #{ship}")
    end
  end

  # A connection that notes the visual effects it is sent.
  defp listen(heard) do
    receive do
      {:"$gen_cast", {:send_packet, :server_spell_visual_list_add, data}} ->
        Agent.update(heard, &(effects(data) ++ &1))

      _ ->
        :ok
    end

    listen(heard)
  end

  defp casts(zone, spell),
    do: Enum.count(actions(zone), fn {_, a} -> match?({:cast, _, ^spell, _}, a) end)
end

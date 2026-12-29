defmodule BezgelorWorld.Quest.FriendmakerTazerTest do
  @moduledoc """
  "Get Along Little Dawngrazer" (Quest2 7191, Malgrave; GitHub #3750): the "Friendmaker" tazer (Spell4 38856) was never
  given, so its step (13189) could only be done by killing Roughback Grazers.

  Two recordings of the live game (https://www.youtube.com/watch?v=ZGm9nq6pU8Q, https://www.youtube.com/watch?v=zj7Ykms7Klo):
  a tazed grazer turns friendly and gallops to Rancher Rishka's Camp, gone 4 s after the use; some uses kill it instead,
  which also does the hidden step 17905; and a herd lies at the camp once the steps are done.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{Abilities, MemoryStore, QuestLog, ZoneAbilities}
  alias BezgelorWorld.Scripts.FriendmakerTazer
  alias BezgelorWorld.Spell.Caster
  alias BezgelorWorld.Zone.VisibilityGates

  # (the first load of the world takes long on a busy machine)
  @moduletag timeout: 300_000

  @quest 7191
  @step 13_189
  @tazer 38_856
  @instakill 64_892
  @grazer 34_773
  @herd 35_470
  @wild 1103
  @friendly 219
  @camp {2240.1, -904.3, 4187.3}
  # A captured grazer 53 m from the camp.
  @near {2287.4, -898.9, 4211.4}
  @dominion 166

  describe "the tool" do
    test "is on the tracker while its step is open" do
      assert ZoneAbilities.spell_for(@step) == @tazer
      assert ZoneAbilities.radius(@tazer) == 18.0
      refute ZoneAbilities.spends_unit?(@tazer)
      assert {@tazer, @step} in Abilities.wanted(QuestLog.new([log_row([6, 0])]))
      assert Abilities.allowed?(QuestLog.new([log_row([0, 0])]), @tazer)
      refute Abilities.allowed?(QuestLog.new([log_row([7, 0], 2)]), @tazer)
      assert {FriendmakerTazer, nil} in BezgelorWorld.Script.Registry.lookup(:spell, @tazer)
    end

    test "kills in one use of five unless its binding says otherwise" do
      assert FriendmakerTazer.kill_chance(nil) == 0.2
      assert FriendmakerTazer.kill_chance(%{kill_chance: 1.0}) == 1.0
    end
  end

  test "Insta-Gib kills a grazer that would deflect any other hit" do
    {:ok, spell} = Store.get(:spells, @instakill)
    [row] = Store.get_spell4_effects(@instakill)

    unit = %{
      name: "",
      position: @near,
      hit_radius: 1.0,
      level: 41,
      health: 19_693,
      max_health: 19_693,
      shield: 0,
      max_shield: 0,
      alive?: true
    }

    # (UnitProperty 101 at 1.0: it deflects every hit that can be deflected)
    grazer =
      Map.merge(unit, %{
        guid: 2,
        type: :creature,
        creature_id: @grazer,
        entity_type: 0,
        faction: @friendly,
        properties: %{101 => 1.0}
      })

    player = Map.merge(unit, %{guid: 1, type: :player, faction: @dominion, properties: %{}})
    targets = [%{flags: 2, unit: grazer, effects: []}]

    {[%{effects: [%{damage: hit}]}], actions, _} =
      Caster.run_effect(row, spell, player, {targets, [], []}, %{})

    assert [amount] = for({:damage, 2, amount, _} <- actions, do: amount)
    assert amount >= 19_693

    # The client bursts the body for a killing blow that is critical (1) and above 5 % of the maximum health.
    assert %{killed_target: true, combat_result: 1} = hit
  end

  describe "the way home" do
    test "starts where the grazer stands and leads towards the camp until it is gone" do
      samples = FriendmakerTazer.way_home(@near)
      assert {0, @near, _} = hd(samples)
      {ms, last, _} = List.last(samples)
      assert ms == FriendmakerTazer.gone_ms() - 300, "on its way until it is gone"
      assert flat(last, @camp) < 10.0
      # Every sample is nearer the camp than the one before.
      distances = Enum.map(samples, fn {_, at, _} -> flat(at, @camp) end)
      assert distances == Enum.sort(distances, :desc)
    end

    test "ends on the steppes for one from far off, and on the spot for one in the camp" do
      far = {2559.9, -904.2, 4138.2}
      {ms, last, _} = List.last(FriendmakerTazer.way_home(far))
      assert_in_delta flat(far, last), 48.1, 0.5
      assert ms == 3_700
      assert [{0, @camp, _}] = FriendmakerTazer.way_home(@camp)
    end
  end

  describe "a use that sends the grazer home" do
    setup do: start(0.0)

    test "counts once, turns it friendly, and it is gone after 4 s", %{
      id: id,
      zone: zone,
      guid: guid
    } do
      pid = pid(zone)
      unit = near(zone)
      taze(zone, guid, unit)
      assert eventually(fn -> objectives(id) == [1, 0] end, 5_000), inspect(objectives(id))
      assert creature(zone, unit).entity.faction == @friendly
      assert_action(zone, {:pose, ^unit, [_ | _]})

      assert eventually(fn -> creature(zone, unit).ai.state == :dead end, 6_000)
      assert objectives(id) == [1, 0], "its leaving is no kill"
      refute Enum.any?(actions(zone), &match?({_, {:player_cast, _, @instakill, _}}, &1))

      # It comes back as the wild grazer it was.
      send(pid, {:respawn_creature, unit})
      assert eventually(fn -> creature(zone, unit).ai.state != :dead end, 2_000)
      assert creature(zone, unit).entity.faction == @wild
      assert flat(creature(zone, unit).entity.position, @near) < 2.0
      assert pid(zone) == pid
    end

    test "a second player's use of the same grazer counts too and starts nothing anew", %{
      id: id,
      zone: zone,
      guid: guid
    } do
      {other_id, other} = join(zone)
      unit = near(zone)
      beside(zone, guid, unit)
      beside(zone, other, unit)
      press(zone, guid, unit)
      press(zone, other, unit)
      assert eventually(fn -> objectives(id) == [1, 0] end, 5_000)
      assert eventually(fn -> objectives(other_id) == [1, 0] end, 5_000)
      assert eventually(fn -> creature(zone, unit).ai.state == :dead end, 6_000)
      assert Enum.count(actions(zone), &match?({_, {:pose, ^unit, _}}, &1)) == 1
      assert Enum.count(actions(zone), &match?({_, {:leave, ^unit}}, &1)) == 1
      assert creature(zone, unit).entity.faction == @wild
    end

    test "a grazer that fights lets go of the player, and no hit stops it on its way", %{
      id: id,
      zone: zone,
      guid: guid
    } do
      unit = near(zone)
      beside(zone, guid, unit)
      damage(zone, unit, guid, 100)
      assert eventually(fn -> creature(zone, unit).ai.state == :combat end, 5_000)
      press(zone, guid, unit)
      assert eventually(fn -> objectives(id) == [1, 0] end, 5_000)
      assert_action(zone, {:pose, ^unit, _}, 5_000)
      damage(zone, unit, guid, 100)

      seen =
        Stream.repeatedly(fn ->
          Process.sleep(50)
          creature(zone, unit)
        end)
        |> Enum.take_while(&(&1.ai.state != :dead))

      assert seen != []
      for c <- seen, do: assert(c.ai.state != :combat and match?(%{posed: true}, c.move))
      assert creature(zone, unit).entity.faction == @wild
      refute Map.has_key?(creature(zone, unit), :script_flags)
    end

    test "the gallop waits until the fight is over", %{zone: zone, guid: guid} do
      unit = near(zone)
      beside(zone, guid, unit)
      damage(zone, unit, guid, 100)
      assert eventually(fn -> creature(zone, unit).ai.state == :combat end, 5_000)
      trigger(zone, "FriendmakerTazer", :on_timer, [{:gallop, unit}, nil])
      assert_action(zone, {:pose, ^unit, _}, 5_000)

      assert [:evade | _] =
               for(
                 {_, action} <- actions(zone),
                 elem(action, 0) in [:evade, :pose],
                 do: elem(action, 0)
               )

      assert Enum.count(actions(zone), &match?({_, {:pose, ^unit, _}}, &1)) == 1
    end
  end

  describe "a use that kills" do
    setup do: start(1.0)

    test "counts once, does the hidden step, and gives no loot", %{id: id, zone: zone, guid: guid} do
      pid = pid(zone)
      unit = near(zone)
      beside(zone, guid, unit)
      pressed = System.system_time(:millisecond)
      press(zone, guid, unit)
      assert eventually(fn -> creature(zone, unit).ai.state == :dead end, 5_000)

      # (the spell runs in phases: at its start, 1 ms later and as its bar runs out)
      [used] = for %{action: {:use_unit, _, _}, at: at} <- Instance.scripts(zone, :log), do: at
      assert used - pressed >= 990
      assert eventually(fn -> objectives(id) == [1, 1] end, 2_000), inspect(objectives(id))
      Process.sleep(500)
      assert objectives(id) == [1, 1], "the death does not count beside the use"
      assert_action(zone, {:set_flags, ^unit, %{no_loot: true}})
      assert Enum.any?(collect_packets(200), fn {op, _} -> op == :server_experience_gained end)

      # It comes back as the wild grazer it was, with its loot.
      assert_action(zone, {:clear_flags, ^unit, [:no_loot | _]}, 6_000)
      refute Map.has_key?(creature(zone, unit), :script_flags)
      assert creature(zone, unit).entity.faction == @wild
      assert pid(zone) == pid
    end

    test "is no kill for a grazer running home from a fight", %{id: id, zone: zone, guid: guid} do
      unit = near(zone)
      beside(zone, guid, unit)
      evading(zone, unit)
      press(zone, guid, unit)
      assert eventually(fn -> objectives(id) == [1, 0] end, 5_000), inspect(objectives(id))
      refute Enum.any?(actions(zone), &match?({_, {:player_cast, _, @instakill, _}}, &1))
    end
  end

  describe "a use that kills, the last of the seven" do
    setup do: start(1.0, [6, 0])

    test "finishes the quest with the hidden step", %{id: id, zone: zone, guid: guid} do
      taze(zone, guid, near(zone))
      assert eventually(fn -> objectives(id) == [7, 1] end, 5_000), inspect(objectives(id))
      assert quest(id).state == QuestLog.state(:achieved)
    end
  end

  describe "the last of the seven uses, and no grazer killed" do
    setup do: start(0.0, [6, 0])

    test "finishes the quest without the hidden step, which would ring Rishka's call", %{
      id: id,
      zone: zone,
      guid: guid
    } do
      taze(zone, guid, near(zone))

      assert eventually(fn -> quest(id).state == QuestLog.state(:achieved) end, 5_000),
             inspect(objectives(id))

      assert objectives(id) == [7, 0]
    end
  end

  describe "the herd at the camp" do
    test "is nine grazers that lie in a ring, friendly to both sides" do
      herd = herd()
      assert length(herd) == 9

      for spawn <- herd,
          do: assert(%{"faction1" => @friendly, "stand_state" => 2, "area_id" => 415} = spawn)

      assert herd |> Enum.map(& &1["rotation"]) |> Enum.uniq() |> length() == 9

      for %{"position" => [x, _, z]} <- herd,
          do: assert_in_delta(flat({x, 0, z}, @camp), 40.0, 10.0)
    end

    test "is there from the last step on, and not before" do
      gate = VisibilityGates.gate(@herd)
      refute VisibilityGates.shown?(gate, QuestLog.new([]))
      refute VisibilityGates.shown?(gate, QuestLog.new([log_row([6, 0], 1)]))
      assert VisibilityGates.shown?(gate, QuestLog.new([log_row([7, 0], 2)]))
      assert VisibilityGates.shown?(gate, QuestLog.new([log_row([7, 0], 3)]))
    end
  end

  defp start(kill_chance, progress \\ [0, 0]) do
    zone =
      start_zone(
        world_id: 1061,
        instance_id: 866_000 + System.unique_integer([:positive]),
        load_timeout: 240_000,
        scripts: [{:spell, [@tazer], FriendmakerTazer, %{kill_chance: kill_chance}}]
      )

    {id, guid} = join(zone, progress)
    {:ok, id: id, zone: zone, guid: guid}
  end

  defp join(zone, progress \\ [0, 0]) do
    id = 76_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, log_row(progress))

    guid =
      enter(zone, connection(),
        id: id,
        position: @near,
        character: [level: 41, faction_id: @dominion, race: 5]
      )

    {id, guid}
  end

  defp log_row(progress, state \\ 1),
    do: %{id: @quest, state: state, flags: 2, objectives: progress, reset: nil}

  defp quest(id), do: id |> MemoryStore.dump() |> get_in([:quests, @quest])
  defp objectives(id), do: (quest(id) || %{})[:objectives]

  defp near(zone) do
    zone
    |> creatures_of(@grazer, @near, 30.0)
    |> Enum.min_by(&flat(&1.entity.position, @near))
    |> then(& &1.entity.guid)
  end

  defp beside(zone, guid, unit) do
    {x, y, z} = creature(zone, unit).entity.position
    Instance.player_moved(zone, guid, {x + 5.0, y, z}, nil)
  end

  defp press(zone, guid, unit) do
    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: @tazer,
      target_id: unit,
      client_cast_id: System.unique_integer([:positive])
    })
  end

  defp taze(zone, guid, unit) do
    beside(zone, guid, unit)
    press(zone, guid, unit)
  end

  # On its way home from a fight for the next 6 s.
  defp evading({world, instance}, unit) do
    now = System.monotonic_time(:millisecond)

    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      update_in(state.zone_creatures.creatures[unit], fn c ->
        at = c.entity.position
        move = %{from: at, to: at, started_at: now, arrives_at: now + 6_000}
        %{c | ai: %{c.ai | state: :evade}} |> Map.put(:move, move)
      end)
    end)
  end

  defp herd do
    :code.priv_dir(:bezgelor_data)
    |> Path.join("data/designed_spawns.json")
    |> File.read!()
    |> Jason.decode!()
    |> Map.fetch!("spawns")
    |> Enum.filter(&(&1["creature_id"] == @herd))
  end

  defp creature(zone, unit), do: Instance.get_creature(zone, unit)
  defp pid({world, instance}), do: GenServer.whereis(Instance.via_tuple(world, instance))
  defp flat({x1, _, z1}, {x2, _, z2}), do: :math.sqrt((x1 - x2) ** 2 + (z1 - z2) ** 2)
end

defmodule BezgelorWorld.Shiphand.InfestationCyclopeanTest.Spawner do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature_id, position}, _ctx),
    do: [{:spawn, creature_id, position, tag: :boss, count: 1, yaw: 0.0}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Shiphand.InfestationCyclopeanTest do
  @moduledoc """
  Infestation's Cyclopean Parasite (`BezgelorWorld.Scripts.InfestationCyclopean`): Divide and Conquer's three
  Spawnlings come out of its telegraphs and the boss stays in the ground until they are dead (a community tester on
  retail); Splattering Slime lands three times along its steps, and its own ForcedMove rows move nothing on the server.
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.ShiphandHelpers

  alias BezgelorData.Instances
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.InfestationCyclopean, as: Cyclopean
  alias BezgelorWorld.Spell.SupportEffects

  @boss 26_833
  @spawnling 53_325
  @at {0.0, -499.0, 45.0}

  # (the boss's own binding, as the registry has it: the test zone binds only what it is given)
  defp zone(difficulty \\ 0) do
    [{Cyclopean, args}] = Registry.lookup(:creature, @boss)

    start_zone(
      instance: %{kind: :expedition, owner: nil, difficulty: difficulty, defeated: []},
      scripts: [
        {:map, :all, BezgelorWorld.Shiphand.InfestationCyclopeanTest.Spawner, nil},
        {:creature, [@boss], Cyclopean, args}
      ]
    )
  end

  # Hurt the boss in small blows until its health is at most `fraction` of its maximum.
  defp hurt_to(zone, guid, health, fraction, blows \\ 200) do
    e = health.()

    cond do
      e.health <= e.max_health * fraction ->
        :ok

      blows == 0 ->
        flunk("the boss stays at #{e.health}/#{e.max_health}")

      true ->
        damage(zone, guid, player_guid(), max(round(e.max_health * 0.04), 1))
        Process.sleep(20)
        hurt_to(zone, guid, health, fraction, blows - 1)
    end
  end

  defp near({ax, ay, az}, {bx, by, bz}), do: abs(ax - bx) < 1.0e-6 and abs(ay - by) < 1.0e-6 and abs(az - bz) < 1.0e-6

  test "the boss runs its own module, both difficulties" do
    assert [{Cyclopean, _}] = Registry.lookup(:creature, @boss)
    assert [{Cyclopean, _}] = Registry.lookup(:creature, 69_019)

    enc = Enum.find(Instances.for_world(1232)["encounters"], &(&1["id"] == "cyclopean_parasite"))
    assert enc["script"]["module"] == "InfestationCyclopean"
  end

  test "the Spawnlings come 6 m ahead and 6 m to either side; the slime lands 0, 7 and 14 m ahead" do
    # yaw 0 looks towards -z (Spell.SupportEffects, BezgelorCore.Telegraph)
    [ahead, side_a, side_b] = Cyclopean.spawnling_places({0.0, 0.0, 0.0}, 0.0)
    assert near(ahead, {0.0, 0.0, -6.0})
    assert near(side_a, {-6.0, 0.0, 0.0}) or near(side_a, {6.0, 0.0, 0.0})
    assert near(side_b, {-elem(side_a, 0), 0.0, 0.0})

    [l0, l1, l2] = Cyclopean.slime_landings({0.0, 0.0, 0.0}, 0.0)
    assert near(l0, {0.0, 0.0, 0.0}) and near(l1, {0.0, 0.0, -7.0}) and near(l2, {0.0, 0.0, -14.0})
  end

  test "Divide and Conquer: three Spawnlings, the boss stays down until they are dead" do
    zone = zone()
    :ok = trigger(zone, "Spawner", :on_signal, [:spawn, {@boss, @at}])
    assert eventually(fn -> count_of(zone, @boss) == 1 end, 3_000)

    %{id: id} = Enum.find(script_list(zone), &(&1.module == Cyclopean))
    Instance.scripts(zone, {:trigger, id, :on_timer, [:burrow, nil]})

    assert eventually(fn -> alive_of(zone, @spawnling) == 3 end, 3_000)
    # (the three give experience, once in a run)
    for c <- creatures_of(zone, @spawnling, @at, 60.0), do: assert(c.spawn_def.experience == 3)
    assert {:ok, %{burrowed: true}} = Instance.scripts(zone, {:state, id})

    # A second Divide and Conquer while they live (the boss keeping itself down) brings no more.
    Instance.scripts(zone, {:trigger, id, :on_timer, [:burrow, nil]})
    Process.sleep(1_500)
    assert alive_of(zone, @spawnling) == 3

    kill_all(zone, [@spawnling])
    assert eventually(fn -> match?({:ok, %{burrowed: false}}, Instance.scripts(zone, {:state, id})) end, 3_000)
  end

  test "the Spawnlings come at level 21, in a veteran run at 50 (issue #2956)" do
    for {difficulty, level} <- [{0, 21}, {1, 50}] do
      zone = zone(difficulty)
      :ok = trigger(zone, "Spawner", :on_signal, [:spawn, {@boss, @at}])
      assert eventually(fn -> count_of(zone, @boss) == 1 end, 3_000)
      %{id: id} = Enum.find(script_list(zone), &(&1.module == Cyclopean))
      Instance.scripts(zone, {:trigger, id, :on_timer, [:burrow, nil]})
      assert eventually(fn -> alive_of(zone, @spawnling) == 3 end, 3_000)

      assert for(c <- creatures_of(zone, @spawnling, @at, 50.0), uniq: true, do: c.entity.level) ==
               [level]
    end
  end

  test "Divide and Conquer comes once, when the boss's health reaches 25 %" do
    zone = zone()
    :ok = trigger(zone, "Spawner", :on_signal, [:spawn, {@boss, @at}])
    assert eventually(fn -> count_of(zone, @boss) == 1 end, 3_000)
    [boss] = creatures_of(zone, @boss, @at, 10.0)
    %{id: id} = Enum.find(script_list(zone), &(&1.module == Cyclopean))

    guid = boss.entity.guid
    health = fn -> hd(creatures_of(zone, @boss, @at, 50.0)).entity end

    # Down to half (its shield goes first): nothing yet.
    hurt_to(zone, guid, health, 0.5)
    Process.sleep(500)
    assert {:ok, %{divided: false}} = Instance.scripts(zone, {:state, id})

    hurt_to(zone, guid, health, 0.24)
    assert eventually(fn -> match?({:ok, %{divided: true}}, Instance.scripts(zone, {:state, id})) end, 3_000)
  end

  test "Splattering Slime: an invisible unit at each of its three landings" do
    zone = zone()
    :ok = trigger(zone, "Spawner", :on_signal, [:spawn, {@boss, @at}])
    assert eventually(fn -> count_of(zone, @boss) == 1 end, 3_000)
    %{id: id} = Enum.find(script_list(zone), &(&1.module == Cyclopean))

    # In the fight (its phase begins), then its third ability: Splattering Slime.
    Instance.scripts(zone, {:trigger, id, :on_enter_combat, [player_guid()]})
    assert eventually(fn -> match?({:ok, %{phase: p}} when p != nil, Instance.scripts(zone, {:state, id})) end, 3_000)
    # (its timers of half a second or more are held, its steps too: the landings are fired by hand below)
    hold_timers(zone, id, 500)
    Instance.scripts(zone, {:trigger, id, :on_timer, [{:ability, 2}, nil]})

    # The cast plans its three landings (timers from the cast's start) ...
    assert_action(zone, {:cast, :self, 57_008, _}, 3_000)
    for k <- 1..3, do: assert_action(zone, {:timer, {:landing, ^k}, _, _}, 3_000)

    # ... and each one, when it comes, puts the invisible unit down. (Fired here by hand: the test zone's boss is in
    # the fight only for its script, so the engine walked it home and reset it after its first step.)
    landings = Cyclopean.slime_landings(@at, 0.0)

    for k <- 1..3 do
      Instance.scripts(zone, {:trigger, id, :on_timer, [{:landing, k}, {Enum.at(landings, k - 1), Enum.at(landings, k)}]})
      assert_action(zone, {:spawn, 56_572, _, %{tag: {:slime_landing, ^k}}}, 3_000)
    end

    assert eventually(fn -> count_of(zone, 56_572) == 3 end, 3_000)
  end

  test "Splattering Slime on veteran: the slime is held at level 21, burns whoever stays in it and kills nobody" do
    zone = zone(1)
    # (out of the boss's sight: only the slime hurts)
    far = {150.0, -499.0, 45.0}
    health = 27_820
    player = enter(zone, connection(), position: far, luck: false, character: %{level: 50})
    :ok = Instance.update_entity(zone, player, &%{&1 | health: health, max_health: health})
    :ok = trigger(zone, "Spawner", :on_signal, [:spawn, {@boss, @at}])
    assert eventually(fn -> count_of(zone, @boss) == 1 end, 3_000)
    %{id: id} = Enum.find(script_list(zone), &(&1.module == Cyclopean))

    Instance.scripts(zone, {:trigger, id, :on_timer, [{:landing, 1}, {far, nil}]})
    slime = eventually(fn -> List.first(creatures_of(zone, 56_572, far, 5.0)) end, 3_000)
    assert slime, "no slime: #{inspect(actions(zone) |> Enum.take(-6))}"
    assert slime.entity.level == 21

    # One of its twelve hits is 303 before spread and armor (a critical hit 1.275), all twelve are under a fifth.
    now = fn -> elem(Instance.get_entity(zone, player), 1).health end
    assert eventually(fn -> now.() < health end, 5_000), "the slime did not hurt"
    assert now.() > health - 303 * 3
    assert eventually(fn -> count_of(zone, 56_572) == 0 end, 10_000)
    assert now.() > health * 0.8
  end

  test "Splattering Slime's and Burrowing Assault's own ForcedMove rows move the boss nothing and are not listed" do
    boss = %{guid: 0x4000_0001, type: :creature, position: {0.0, 0.0, 0.0}, rotation: {0.0, 0.0, 0.0}, scripted_moves: [57_008, 38_501]}
    t = %{unit: boss, flags: 0x01, effects: []}
    row = fn kind -> %{spellId: 57_008, effectType: 3, dataBits00: kind, dataBits01: 1_097_859_072, dataBits02: 1_097_859_072, dataBits03: 900} end
    apply_row = fn kind, unit, spell -> SupportEffects.apply(0x03, row.(kind), 1, %{t | unit: unit}, 0, %{id: spell}, unit, [], {[%{t | unit: unit}], [], []}) end

    # kind 4 (back 15 m): no move, not listed
    assert {[%{effects: []}], [], []} = apply_row.(4, boss, 57_008)
    # kind 5 (in place, half a turn on the client) and Burrowing Assault's kind 9 (to its target): the same
    assert {[%{effects: []}], [], []} = apply_row.(5, boss, 57_008)
    assert {[%{effects: []}], [], []} = apply_row.(9, boss, 38_501)
    # another spell of the boss, or a boss without the flag: moved as before
    assert {_, [{:forced_move, _, {_, _, z}}], _} = apply_row.(4, boss, 1)
    assert_in_delta z, 15.0, 1.0e-6
    assert {_, [{:forced_move, _, _}], _} = apply_row.(4, Map.delete(boss, :scripted_moves), 57_008)
  end
end

defmodule BezgelorWorld.Quest.FlushTheAmbushTest.Gardener do
  @moduledoc false
  use BezgelorWorld.Script, map: 0, name: "Gardener"
  @impl true
  def on_signal(:plant, at, _ctx), do: [{:spawn, 31_054, at, tag: :bush, faction: 219, level: 8}]
end

defmodule BezgelorWorld.Quest.FlushTheAmbushTest do
  @moduledoc """
  "Flush the Ambush" (6625, Celestion; GitHub #4185, #1010): the Decloaking Grenade (Spell4 34684) searches a Suspicious Bush
  (31054) for objective 12521, and the Bonerazer Ambushers (30600) that hide in the bushes are the kills of objective 10299.

  What retail recordings show (`BezgelorWorld.Scripts.SuspiciousBushes` names them): the grenade destroys the bush 750 ms
  after its burst and leaves the ambusher knocked down (35045); one who comes too close is attacked out of the bush, which
  goes a second later and does not count as searched. No ambusher stands beside a bush. The client can take a standing one for
  the target of the grenade ("Invalid target"), and then it sends no throw.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.{AmpWire, DesignedSpawns}
  alias BezgelorWorld.Quest.{Info, MemoryStore}
  alias BezgelorWorld.Script.{Context, Registry}
  alias BezgelorWorld.Scripts.SuspiciousBushes
  alias BezgelorWorld.Zone.{CreatureAbilityRotation, CreatureCombat}

  @quest 6625
  @grenade 34_684
  @knockdown 35_045
  @bush 31_054
  @ambusher 30_600
  @grenade_objective 12_521
  @kill_objective 10_299
  @at {1204.193, -904.3789, -1971.643}

  test "no ambusher stands in the world: each is in his bush" do
    refute Enum.any?(DesignedSpawns.for_world(51), &(&1.creature_id == @ambusher))
  end

  # (as in 94ILYzZE7o8 at 1:38 and 1:01)
  test "an ambusher fights with Furious Strikes and Slash and Dash" do
    abilities =
      CreatureAbilityRotation.for_creature(@ambusher, CreatureCombat.auto_attacks(@ambusher))

    assert abilities |> Enum.map(& &1.spell4_id) |> Enum.sort() == [54_742, 54_817]
  end

  test "the grenade and both kinds of bushes have their scripts" do
    assert {SuspiciousBushes.Grenade, nil} in Registry.lookup(:spell, @grenade)

    for bush <- SuspiciousBushes.bushes(),
        do: assert({SuspiciousBushes.Bush, nil} in Registry.lookup(:creature, bush))
  end

  describe "a grenade" do
    # (its range)
    setup do: start(16.0)

    test "counts, destroys the bush for everybody and leaves the ambusher knocked down", ctx do
      throw_at(ctx)
      assert eventually(fn -> progress(ctx.id, @grenade_objective) == 1 end, 5_000)
      ambusher = eventually(fn -> ambusher(ctx.zone) end, 5_000)
      assert ambusher, "no ambusher in the bush"
      assert eventually(fn -> not alive?(ctx.zone, ctx.bush) end, 5_000)

      assert eventually(
               fn ->
                 now = System.monotonic_time(:millisecond)
                 states = CreatureCombat.cc_states(creature(ctx.zone, ambusher), now)
                 8 in states and 9 in states
               end,
               2_000
             ),
             "he is neither knocked down nor vulnerable"

      assert eventually(fn -> creature(ctx.zone, ambusher).ai.state == :combat end, 2_000)
      assert_action(ctx.zone, {:apply_aura, _, @knockdown})
      # (he attacks as soon as it is over)
      assert_action(ctx.zone, {:timer, {:up, {:ambusher, 1}, _}, 4_100})

      # (the destroyed bush is no kill of the quest's)
      assert progress(ctx.id, @kill_objective) == 0
      collect_packets(200)
      slay(ctx, ambusher)
      assert eventually(fn -> progress(ctx.id, @kill_objective) == 1 end, 5_000)
      await_packet(:server_experience_gained)
      assert script_errors(ctx.zone) in [0, []]
    end

    test "leaves the bush standing until its damage, and another one then brings nobody else",
         ctx do
      hold(ctx)
      search(ctx)
      ambusher = ambusher(ctx.zone)
      # (as his kill pays, the bush's does not)
      refute Map.has_key?(ambusher.spawn_def, :add_of)
      refute ambusher.spawn_def[:no_loot]
      assert %{no_loot: true, no_experience: true} = creature(ctx.zone, ctx.bush).script_flags

      search(ctx)
      assert length(creatures_of(ctx.zone, @ambusher, @at, 50.0)) == 1
      assert alive?(ctx.zone, ctx.bush)
      assert creature(ctx.zone, ambusher).ai.state == :idle
    end

    test "whose thrower leaves before its damage is given up: the bush hides somebody again",
         ctx do
      # (the search of a grenade that has yet to do its damage)
      search(ctx)
      assert ambusher(ctx.zone)
      Instance.remove_entity(ctx.zone, ctx.guid)

      assert eventually(fn -> ambusher(ctx.zone) == nil end, SuspiciousBushes.dud_ms() + 5_000)
      assert alive?(ctx.zone, ctx.bush)
      refute match?(%{no_loot: true}, creature(ctx.zone, ctx.bush)[:script_flags])

      %{guid: other} = come(ctx.zone, 2.0)
      ambusher = eventually(fn -> ambusher(ctx.zone) end, 2_000)
      assert ambusher, "the bush ambushes nobody any more"
      assert eventually(fn -> creature(ctx.zone, ambusher).ai.target_guid == other end, 2_000)
    end

    test "of a second player destroys the bush after the first has left: the ambusher goes for the second",
         ctx do
      # (the timers are held, so the first search is not given up meanwhile)
      hold(ctx)
      search(ctx)
      ambusher = ambusher(ctx.zone)
      Instance.remove_entity(ctx.zone, ctx.guid)

      # (16 m: beyond the 12 m in which he would notice somebody by himself)
      second = ctx.zone |> come(16.0) |> Map.merge(%{zone: ctx.zone, bush: ctx.bush})
      throw_at(second)
      assert eventually(fn -> not alive?(ctx.zone, ctx.bush) end, 5_000)

      assert eventually(
               fn -> creature(ctx.zone, ambusher).ai.target_guid == second.guid end,
               2_000
             )

      assert length(alive_ambushers(ctx.zone)) == 1
    end

    test "cast at oneself takes no health", ctx do
      throw_at(%{ctx | bush: ctx.guid})
      # (its damage would land 750 ms after the cast)
      Process.sleep(1_500)
      {:ok, player} = Instance.get_entity(ctx.zone, ctx.guid)
      assert player.health == player.max_health
      refute ambusher(ctx.zone)
    end
  end

  # (as in 94ILYzZE7o8 at 1:01 and 1:37)
  test "an ambusher begins with one of his attacks as soon as he is up, if it reaches the thrower" do
    ctx = %{guid: guid} = start(10.0)
    hold(ctx)
    search(ctx)

    Instance.update_creature(
      ctx.zone,
      ambusher(ctx.zone).entity.guid,
      &put_in(&1.ai.state, :combat)
    )

    # (Furious Strikes reaches 5 m, Slash and Dash 14 m)
    up = fn -> trigger(ctx.zone, "Bush", :on_timer, [{:up, {:ambusher, 1}, guid}, nil]) end
    up.()
    assert_action(ctx.zone, {:cast, _, 54_817, ^guid})

    {x, y, z} = @at
    Instance.update_entity(ctx.zone, guid, &%{&1 | position: {x + 20.0, y, z}})
    up.()
    assert Enum.count(actions(ctx.zone), &match?({_, {:cast, _, _, _}}, &1)) == 1
    assert script_errors(ctx.zone) in [0, []]
  end

  test "an ambusher who fights nobody goes after a while, one who fights stays" do
    ctx = start(30.0)
    hold(ctx)
    search(ctx)
    idle = ambusher(ctx.zone)
    look = fn -> trigger(ctx.zone, "Bush", :on_timer, [{:idles, {:ambusher, 1}}, nil]) end

    Instance.update_creature(ctx.zone, idle.entity.guid, &put_in(&1.ai.state, :combat))
    look.()
    assert ambusher(ctx.zone)

    Instance.update_creature(ctx.zone, idle.entity.guid, &put_in(&1.ai.state, :idle))
    look.()
    refute ambusher(ctx.zone)
  end

  # (as at 51:12 to 51:42 of keblFY9jfRQ)
  test "one who has done all searches is still ambushed, and that kill counts" do
    ctx = start(30.0, searches: 5)
    walk_up(ctx)
    ambusher = eventually(fn -> ambusher(ctx.zone) end, 2_000)
    assert ambusher
    slay(ctx, ambusher)
    assert eventually(fn -> progress(ctx.id, @kill_objective) == 1 end, 5_000)
  end

  describe "coming too close" do
    setup do: start(30.0)

    test "he attacks out of the bush, which goes; the search does not count, the kill does",
         ctx do
      hold(ctx)
      walk_up(ctx)
      ambusher = eventually(fn -> ambusher(ctx.zone) end, 2_000)
      assert ambusher, "nobody sprang"
      assert eventually(fn -> creature(ctx.zone, ambusher).ai.state == :combat end, 2_000)

      # The bush still stands (its timer is held). A grenade is too late for it.
      assert alive?(ctx.zone, ctx.bush)
      collect_packets(200)
      throw_at(ctx)
      # (Spell4CastResult 281, "Prerequisites not met", as in the recording)
      assert {_, @grenade, 281} = AmpWire.cast_result(await_packet(:server_spell_cast_result))
      assert alive?(ctx.zone, ctx.bush)
      assert progress(ctx.id, @grenade_objective) == 0

      trigger(ctx.zone, "Bush", :on_timer, [:gone, nil])
      refute alive?(ctx.zone, ctx.bush)
      refute Enum.any?(actions(ctx.zone), &match?({_, {:apply_aura, _, @knockdown}}, &1))

      slay(ctx, ambusher)
      assert eventually(fn -> progress(ctx.id, @kill_objective) == 1 end, 5_000)
      assert progress(ctx.id, @grenade_objective) == 0
    end

    test "nobody springs at one whom a vehicle flies past, one who is still arriving, or a dead one",
         ctx do
      state =
        :sys.get_state(
          GenServer.whereis(Instance.via_tuple(elem(ctx.zone, 0), elem(ctx.zone, 1)))
        )

      player = %{guid: ctx.guid, alive?: true, arriving?: false}

      springs? = fn state, player ->
        key = {:creature, ctx.bush, SuspiciousBushes.Bush}
        context = Context.new(state, key, ctx.bush, %{n: 0, by: nil}, nil, %{}, 0)
        SuspiciousBushes.Bush.on_enter_range(player, context) != :ok
      end

      flown = put_in(state.player_info[ctx.guid][:taxi], %{creature_id: 1})
      assert springs?.(state, player)
      refute springs?.(flown, player)
      refute springs?.(state, %{player | arriving?: true})
      refute springs?.(state, %{player | alive?: false})
    end

    test "nobody springs at a player who keeps away", ctx do
      {x, y, z} = @at

      Instance.update_entity_position(
        ctx.zone,
        ctx.guid,
        {x + SuspiciousBushes.too_close() + 1.0, y, z}
      )

      Process.sleep(700)
      refute ambusher(ctx.zone)
      assert alive?(ctx.zone, ctx.bush)
    end
  end

  describe "in the Cursewood" do
    # (the first load of the world takes long on a busy machine)
    @describetag timeout: 300_000

    test "the twenty bushes walk about, and a destroyed one comes back and hides somebody again" do
      zone =
        start_zone(
          world_id: 51,
          instance_id: 868_000 + System.unique_integer([:positive]),
          load_timeout: 240_000,
          scripts: nil
        )

      bushes = creatures_of(zone, @bush, @at, 1_000.0)
      assert length(bushes) == 20
      walking = Enum.filter(bushes, &match?(%{wander: %{restless: true, speed: 3.0}}, &1))
      assert length(walking) >= 15, "only #{length(walking)} walk"
      assert creatures_of(zone, @ambusher, @at, 1_000.0) == []

      %{entity: %{guid: bush, position: {x, y, z}}} = Enum.min_by(walking, & &1.entity.guid)
      ctx = come(zone, {x + 14.0, y, z}) |> Map.merge(%{zone: zone, bush: bush})

      # It is thrown at in the middle of a walk, and stops.
      assert eventually(fn -> creature(zone, bush).ai.state == :wandering end, 60_000)
      throw_at(ctx)
      assert eventually(fn -> not alive?(zone, bush) end, 5_000)
      [ambusher] = alive_ambushers(zone)
      assert distance(creature(zone, bush).entity.position, ambusher.spawn_position) < 0.5
      slay(ctx, ambusher)

      # It comes back as it was, and hides somebody again.
      assert eventually(fn -> not Map.has_key?(creature(zone, bush), :script_flags) end, 5_000)
      Instance.update_entity_position(zone, ctx.guid, {x + 60.0, y, z})

      send(
        GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1))),
        {:respawn_creature, bush}
      )

      assert eventually(fn -> alive?(zone, bush) end, 5_000)

      # (it may walk on meanwhile)
      assert eventually(
               fn ->
                 {bx, by, bz} =
                   CreatureCombat.current_position(
                     creature(zone, bush),
                     System.monotonic_time(:millisecond)
                   )

                 Instance.update_entity_position(zone, ctx.guid, {bx + 1.0, by, bz})
                 alive_ambushers(zone) != []
               end,
               10_000
             )

      assert script_errors(zone) in [0, []]
    end
  end

  defp start(distance, done \\ [searches: 0]) do
    world = 960_000 + System.unique_integer([:positive])

    zone =
      start_zone(
        world_id: world,
        scripts: [
          {:map, [world], __MODULE__.Gardener, nil},
          {:spell, [@grenade], SuspiciousBushes.Grenade, nil},
          {:creature, SuspiciousBushes.bushes(), SuspiciousBushes.Bush, nil}
        ]
      )

    trigger(zone, "Gardener", :on_signal, [:plant, @at])
    [%{entity: %{guid: bush}}] = creatures_of(zone, @bush, @at, 5.0)
    zone |> come(distance, done) |> Map.merge(%{zone: zone, bush: bush})
  end

  # A player on the quest comes in, so far from the bush (or at a place).
  defp come(zone, where, done \\ [searches: 0]) do
    id = 75_100 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: row(done),
      reset: nil
    })

    {x, y, z} = @at

    guid =
      enter(zone, connection(),
        id: id,
        position: if(is_tuple(where), do: where, else: {x + where, y, z}),
        health: 100_000,
        character: [level: 8, faction_id: 167]
      )

    collect_packets(200)
    %{id: id, guid: guid}
  end

  defp walk_up(ctx) do
    {x, y, z} = @at
    Instance.update_entity_position(ctx.zone, ctx.guid, {x + 2.0, y, z})
  end

  defp throw_at(ctx) do
    request = %{spell4_id: @grenade, target_id: ctx.bush, client_cast_id: 7}
    Instance.cast_objective_ability(ctx.zone, ctx.guid, request)
  end

  # What the bush hears of a throw, without the grenade and so without its damage.
  defp search(ctx), do: trigger(ctx.zone, "Bush", :on_signal, [:searched, ctx.guid])
  defp hold(ctx), do: hold_timers(ctx.zone, script(ctx.zone, "Bush").id)

  defp slay(ctx, ambusher),
    do: Instance.damage_creature(ctx.zone, ambusher.entity.guid, ctx.guid, 1_000_000)

  defp row(searches: n) do
    {:ok, quest} = Info.get(@quest)
    Enum.map(quest.objectives, &if(&1.id == @grenade_objective, do: n, else: 0))
  end

  defp progress(id, objective) do
    {:ok, quest} = Info.get(@quest)
    index = Enum.find_index(quest.objectives, &(&1.id == objective))
    Enum.at((MemoryStore.dump(id) |> get_in([:quests, @quest])).objectives, index)
  end

  defp ambusher(zone), do: List.first(creatures_of(zone, @ambusher, @at, 15.0))

  defp alive_ambushers(zone),
    do: Enum.filter(creatures_of(zone, @ambusher, @at, 1_000.0), &(&1.ai.state != :dead))

  defp creature(zone, %{entity: %{guid: guid}}), do: creature(zone, guid)
  defp creature(zone, guid), do: Instance.get_creature(zone, guid)
  defp alive?(zone, guid), do: match?(%{ai: %{state: s}} when s != :dead, creature(zone, guid))
  defp distance({x, _, z}, {a, _, b}), do: :math.sqrt((x - a) ** 2 + (z - b) ** 2)
end

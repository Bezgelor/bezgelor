defmodule BezgelorWorld.Housing.PlugPartyFlowTest do
  @moduledoc """
  The plugs of `PlugPartyTest` through the real residence zone instance (#1020): what their units do for the player who
  uses them, and that it goes with the plug.
  """
  use BezgelorWorld.Test.PlugHome

  alias BezgelorCore.TimeScale
  alias BezgelorDb.Housing, as: Db
  alias BezgelorWorld.Progress
  alias BezgelorWorld.Scripts.Housing.{AutumnPark, BoxingGym, Festival, LoppParty, MarauderCove}
  alias BezgelorWorld.Zone.Instance

  @plot 2
  @large_plot 1
  @other_large_plot 6

  describe "the Marauder Cove" do
    @tonic 71_523
    @vial 71_525
    @turret 71_526

    defp cove(state, owner), do: state |> at_home(owner) |> build(536, 9, @large_plot)

    # Who of the crew and the notices is there.
    defp there(home) do
      for {member, {id, _, _}} <- MarauderCove.places(), count(home, id) == 1, do: member
    end

    defp wait_for(home, away?) do
      members = Enum.sort(MarauderCove.members(away?))
      wait_until(fn -> Enum.sort(there(home)) == members end, 6_000)
    end

    defp notice(home, member) do
      {id, _, _} = MarauderCove.places()[member]
      hd(units(home, id))
    end

    test "the crew is there, the owner sends it away and calls it back, and all of it goes with the plug",
         %{owner: owner, state: state} do
      home = cove(state, owner)
      wait_for(home, false)
      %{id: rid} = Db.get_by_owner(owner.id)

      # The client shows the notices to the residence's owner, and knows the residence by the plot's socket.
      eviction = notice(home, :eviction)
      assert packet(home, eviction.entity.guid).socket_id == socket(home, owner)

      answer(home, eviction, 0)
      trigger(home, "MarauderCove", :on_timer, [:look, nil])
      assert :captain in there(home)

      answer(home, eviction, 1)
      wait_for(home, true)
      assert %{"1:cove" => [1]} = Db.load(rid).garden

      answer(home, notice(home, :recruitment), 1)
      wait_for(home, false)
      refute Map.has_key?(Db.load(rid).garden, "1:cove")

      unplug(home)
      wait_until(fn -> there(home) == [] end, 6_000)
    end

    test "a visitor's yes leaves the crew where it is; the same yes from the owner sends it away",
         %{owner: owner, state: state} do
      home = cove(state, owner)
      wait_for(home, false)
      %{id: rid} = Db.get_by_owner(owner.id)
      go(home, notice(home, :eviction).entity.position)

      yes = fn ->
        trigger(home, "MarauderCove", :on_interaction_answer, [
          home.player,
          MarauderCove.spells().evict,
          :succeeded
        ])

        trigger(home, "MarauderCove", :on_timer, [:look, nil])
      end

      # (the residence becomes somebody else's, so that the player is its visitor)
      :sys.replace_state(home.pid, &put_in(&1.housing.residence.owner_id, owner.id + 1))
      yes.()
      assert :captain in there(home)
      refute Map.has_key?(Db.load(rid).garden || %{}, "1:cove")

      :sys.replace_state(home.pid, &put_in(&1.housing.residence.owner_id, owner.id))
      yes.()
      wait_for(home, true)
    end

    test "with two coves a notice is about its own crew", %{owner: owner, state: state} do
      first = cove(state, owner)
      second = build(first, 536, 9, @other_large_plot)
      captain = elem(MarauderCove.places().captain, 0)
      wait_until(fn -> length(units(first, captain, 200.0)) == 2 end, 6_000)

      # At the second one's notice, on the side of the first, whose journal is nearer there than its own.
      {id, _, _} = MarauderCove.places().eviction
      %{position: {_, _, other}} = node(first, 71_624)
      %{position: {_, _, own}} = node(second, 71_624)
      notice = units(first, id, 200.0) |> Enum.max_by(&abs(elem(&1.entity.position, 2) - other))
      {x, y, z} = notice.entity.position
      z = if other > z, do: z + 2.9, else: z - 2.9
      assert abs(z - other) < abs(z - own)
      cast_at(first, notice, {x, y, z})

      %{id: rid} = Db.get_by_owner(owner.id)
      wait_until(fn -> length(units(first, captain, 200.0)) == 1 end, 6_000)
      assert %{"6:cove" => [1]} = garden = Db.load(rid).garden
      refute Map.has_key?(garden, "1:cove")
    end

    # The question answered with yes by a player who stands at `position`.
    defp cast_at(home, notice, position),
      do: answer(home, %{guid: notice.entity.guid, position: position}, 1)

    test "a bottle is drunk up, and another stands there later; the Vial stuns its drinker", %{
      owner: owner,
      state: state
    } do
      on_exit(fn -> TimeScale.put_factor!(1) end)
      home = cove(state, owner)
      vial = node(home, @vial)
      use_unit(home, vial)

      # (the spell also has a lasting look: it is the crowd control itself, CCStates 0, that is asked for)
      wait_until(fn -> {82_232, 0} in held(home) end, 5_000)
      wait_until(fn -> count(home, @vial) == 0 end, 5_000)

      # (a minute is 2 s from here on)
      TimeScale.put_factor!(30)
      assert count(home, @tonic) == 2
      use_unit(home, node(home, @tonic))
      wait_until(fn -> count(home, @tonic) == 1 end, 8_000)
      wait_until(fn -> count(home, @tonic) == 2 end, 8_000)
    end

    test "a turret is the gun of its prop", %{owner: owner, state: state} do
      home = cove(state, owner)
      %{guid: guid} = node(home, @turret)
      packet = packet(home, guid)
      assert packet.active_prop_id == 7_030_677
      assert packet.socket_id == socket(home, owner)
      assert packet.display_info == 23_294
    end
  end

  describe "the Lopp Party" do
    @chief 42_373
    @incense 42_280

    test "the guests are friendly people beside its challenge, and the chief gives his speech to who is near him",
         %{owner: owner, state: state} do
      home = state |> at_home(owner) |> build(344, 34, @large_plot)
      assert count(home, @incense) == 1

      for %{creature_id: id, guid: guid} <- home.nodes do
        %{entity: entity} = Instance.get_creature(home.key, guid)

        assert BezgelorWorld.Faction.disposition(entity.faction, owner.faction_id) != :hostile,
               "#{id}"

        # Seen as it is and alive: what the client asks of a unit to say its lines.
        assert packet(home, guid).display_info > 0 and entity.health > 0, "#{id}"
      end

      speak = fn line -> trigger(home, "LoppParty", :on_timer, [:speech, line]) end

      said = fn ->
        for {:say, _, {:text_id, text}} <- log(home), text in LoppParty.speech(), do: text
      end

      %{position: {x, y, z}} = node(home, @chief)
      go(home, {x + 40.0, y, z})
      speak.(0)
      assert said.() == []

      go(home, {x + 3.0, y, z})
      for line <- 0..2, do: speak.(line)
      wait_until(fn -> length(said.()) == 3 end, 2_000)
      assert Enum.sort(said.()) == LoppParty.speech()
    end
  end

  describe "the Autumn Park" do
    @jabbit 75_578
    @rowsdower 75_581

    # How many feedings are on an animal.
    defp fed(home, guid) do
      auras = (Instance.get_creature(home.key, guid) || %{})[:auras] || %{}
      Enum.count(auras, fn {_, aura} -> aura.spell4_id == AutumnPark.spells().feed end)
    end

    # An achievement's count so far.
    defp counted(owner, id) do
      {:ok, %{achievements: achievements}} = Progress.state(owner.id)
      Map.get(achievements.rows, id, %{data0: 0}).data0
    end

    test "an animal fed twice bursts, counts once and another comes; all of them go with the plug",
         %{owner: owner, state: state} do
      home = state |> at_home(owner) |> build(565, 2, @plot)
      wait_until(fn -> count(home, @jabbit) == 3 and count(home, @rowsdower) == 2 end, 5_000)

      jabbit = hd(units(home, @jabbit))
      guid = jabbit.entity.guid
      use_unit(home, jabbit)
      wait_until(fn -> fed(home, guid) == 1 end, 5_000)
      # Larger, for whoever comes later too; nothing counted yet.
      wait_until(fn -> Instance.get_creature(home.key, guid).spawn_def[:scale] == 1.2 end, 2_000)
      assert counted(owner, 7083) == 0

      # (the first feeding's cooldown is 1.65 s)
      Process.sleep(1_700)
      use_unit(home, jabbit)
      wait_until(fn -> count(home, @jabbit) == 2 end, 10_000)
      assert Instance.get_creature(home.key, guid) == nil
      assert counted(owner, 7083) == 1

      # The one that comes back is a new one.
      [{:timer, {:back, tag}, _}] =
        for {:timer, {:back, _}, _} = timer <- log_timers(home), do: timer

      trigger(home, "AutumnPark", :on_timer, [{:back, tag}, nil])
      wait_until(fn -> count(home, @jabbit) == 3 end, 5_000)
      for unit <- units(home, @jabbit), do: assert(fed(home, unit.entity.guid) == 0)

      unplug(home)
      wait_until(fn -> count(home, @jabbit) == 0 and count(home, @rowsdower) == 0 end, 6_000)
    end

    defp log_timers(home), do: Enum.filter(log(home), &match?({:timer, _, _}, &1))

    test "a bench is a seat on the bench the cell draws", %{owner: owner, state: state} do
      home = state |> at_home(owner) |> build(565, 2, @plot)

      for %{guid: guid} <- home.nodes do
        packet = packet(home, guid)
        assert packet.active_prop_id in [7_306_039, 7_306_043]
        assert packet.socket_id == socket(home, owner)
      end
    end
  end

  describe "the Boxing Gym" do
    @punching_bag 65_243
    @speed_bag 65_247

    test "the Speed Bag warms up who keeps its beat; the Punching Bag takes hits and gives none",
         %{owner: owner, state: state} do
      home = state |> at_home(owner) |> build(521, 4, @large_plot)
      bag = node(home, @speed_bag)

      answer(home, bag, 0)
      refute has?(home, BoxingGym.warmed_up())
      answer(home, bag, 1)
      wait_until(fn -> has?(home, BoxingGym.warmed_up()) end, 5_000)

      punching_bag = Instance.get_creature(home.key, node(home, @punching_bag).guid)
      assert BezgelorWorld.Zone.CreatureCombat.training_dummy?(punching_bag)
      assert BezgelorWorld.Faction.can_attack?(owner.faction_id, punching_bag.entity.faction)
      assert packet(home, punching_bag.entity.guid).active_prop_id == 6_101_808
    end
  end

  describe "the Customization Station" do
    test "runes are made at its station, and its Modificator is a stylist", %{
      owner: owner,
      state: state
    } do
      home = state |> at_home(owner) |> build(522, 2, @plot)
      %{position: at} = station = node(home, 49_962)
      go(home, at)

      assert BezgelorWorld.Crafting.station_serves?(station.creature_id, %{
               tradeSkillId: BezgelorData.Tradeskills.id(:runecrafting)
             })

      stylist = node(home, 65_465)
      refute BezgelorWorld.Vendor.offered?(stylist.creature_id)
      # Seen as it is, and nobody's enemy.
      assert packet(home, stylist.guid).display_info == 21_339
      %{entity: entity} = Instance.get_creature(home.key, stylist.guid)
      assert BezgelorWorld.Faction.disposition(entity.faction, owner.faction_id) != :hostile
    end
  end

  describe "Festival Tier 1" do
    test "who uses the table eats", %{owner: owner, state: state} do
      home = state |> at_home(owner) |> build(152, 1, @plot)
      use_unit(home, node(home, 39_909))
      wait_until(fn -> Festival.meal() in casts(home) end, 5_000)
    end

    defp casts(home), do: for({:player_cast, _, spell, _} <- log(home), do: spell)
  end
end

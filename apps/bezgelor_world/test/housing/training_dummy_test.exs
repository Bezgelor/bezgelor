defmodule BezgelorWorld.Housing.TrainingDummyTest do
  @moduledoc """
  The training dummies of a home (#2557 and the Training Grounds of #1020): the Target Dummy a finished
  Training Grounds plug stands (Creature2 50715) and the five Holo-Target decor (65803 to 65807). They can be
  attacked, their attacker is in combat with them, and they do nothing back.

  Before, a Holo-Target was sent as Friendly To All (219), so no player could attack it; with its own faction
  alone it ran after the player who hit it.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Housing, as: Data
  alias BezgelorProtocol.Packets.World.{ServerEntityCreate, ServerEntityHealthUpdate, ServerEntityStandState}
  alias BezgelorWorld.{CreatureViewers, Faction}
  alias BezgelorWorld.Housing.{Plugs, Props}
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures, HousingProps, SceneProps}

  @residence 1229
  @training_grounds 91
  @target_dummy 50_715
  @holo_targets [65_803, 65_804, 65_805, 65_806, 65_807]
  @players [167, 166]
  @player 10
  @yaw 0.5

  defp spawned(spawn_def) do
    {{:ok, guid}, cs} = Creatures.spawn_dynamic(Creatures.new(@residence), spawn_def)
    Map.fetch!(cs.creatures, guid)
  end

  defp target_dummy(level \\ 30) do
    [spawn_def] = Plugs.prop_unit_spawns(7, 2, @training_grounds, 0, {0.0, 0.0, 0.0}, level)
    spawned(spawn_def)
  end

  # The unit `Zone.HousingProps` stands for a placed decor whose active prop is `creature_id`.
  defp decor_unit(creature_id) do
    %{id: info} = Enum.find(Data.decor_list(), &(&1.creature2IdActiveProp == creature_id))
    half = @yaw / 2

    decor = %{
      decor_type: 4,
      decor_info_id: info,
      position: {1.0, -700.0, 2.0},
      rotation: {0.0, :math.sin(half), 0.0, :math.cos(half)}
    }

    state = %{
      housing: %{residence: %{id: 7, property_info_id: 35, decor: %{55 => decor}}},
      zone_creatures: Creatures.new(@residence),
      player_info: %{}
    }

    state = HousingProps.reconcile(state)
    Map.fetch!(state.zone_creatures.creatures, HousingProps.unit_of(state, 55))
  end

  defp dummies, do: [target_dummy() | Enum.map(@holo_targets, &decor_unit/1)]

  defp player(dummy, faction, distance) do
    {x, y, z} = dummy.entity.position

    %{
      @player => %{
        position: {x + distance, y, z},
        hit_radius: 1.0,
        faction: faction,
        level: 30,
        alive?: true,
        connection: nil
      }
    }
  end

  # The zone's creatures with one dummy, hit by the player.
  defp hit(dummy, now) do
    guid = dummy.entity.guid
    cs = %{Creatures.new(@residence) | creatures: %{guid => dummy}}
    Map.fetch!(Creatures.enter_combat(cs, guid, @player, now).creatures, guid)
  end

  # What the players who see the unit are told of it, by the messages' names: its moves and turns
  # (`:server_entity_command`), its stance, its health.
  defp told do
    receive do
      {:"$gen_cast", {:send_packet, opcode, _data}} -> [opcode | told()]
    after
      0 -> []
    end
  end

  defp said_to_client(c), do: ServerEntityCreate.from_creature(c)

  test "who comes upon a dummy in a fight is told of the fight, and of no stance" do
    for dummy <- dummies() do
      # (as the zone hands it to a connection: only what the view reads)
      packets = dummy |> hit(1_000) |> Creatures.view_state() |> BezgelorProtocol.CreatureView.packets_for()
      assert List.keymember?(packets, :server_unit_entered_combat, 0)
      refute List.keymember?(packets, :server_entity_stat_update_integer, 0)
    end
  end

  test "the client is sent each dummy's own faction, one the players of both sides may attack (#2557)" do
    for %{entity: %{creature_id: id}} = dummy <- dummies() do
      assert said_to_client(dummy).faction1 == 1277, "#{id} is sent as #{said_to_client(dummy).faction1}"
      for faction <- @players, do: assert(Faction.can_attack?(faction, 1277))
    end
  end

  test "the Holo-Targets are the only usable decor the players may attack; the rest is Friendly To All and passive" do
    props = Map.keys(Props.all())
    assert Enum.sort(Enum.filter(props, &Props.training_dummy?/1)) == @holo_targets

    # The first of the others that is a decor's active prop.
    active = MapSet.new(Data.decor_list(), & &1.creature2IdActiveProp)
    other = props |> Enum.sort() |> Enum.find(&(&1 not in @holo_targets and &1 in active and Props.display_info(&1)))
    unit = decor_unit(other)
    assert said_to_client(unit).faction1 == 219
    assert unit.script_flags == %{passive: true}
    refute CreatureCombat.training_dummy?(unit)
    assert unit.spawn_def.respawn_time_ms == 0
  end

  # A T-2 Holo-Target placed in a client (2026-12-23), as the client reported it both ways. Before, its unit stood
  # 715 m up and 60 m away from the dummy the player saw, and could not be hit.
  test "a Holo-Target stands where the player sees the decor (#2557)" do
    decor = %{
      decor_type: 4,
      decor_info_id: 1782,
      position: {-81.6832275390625, 0.2906494140625, -14.1131591796875},
      rotation: {0.0, 0.363758563995, 0.0, 0.931492}
    }

    assert %{55 => %{creature_id: 65_806, position: {x, y, z}, yaw: yaw}} =
             HousingProps.wanted(%{decor: %{55 => decor}})

    assert {x, y, z} == {1457.8868408203125, -714.7093505859375, 1521.6832275390625}
    assert_in_delta yaw, 2 * :math.atan2(0.915881335735321, 0.401449054479599), 0.0001
  end

  test "a dummy never starts a fight" do
    for dummy <- dummies(), faction <- @players do
      assert CreatureCombat.aggro_target(dummy, player(dummy, faction, 2.0), dummy.entity.position) == nil
    end
  end

  test "hit, a dummy is in combat with the player and neither moves, turns, swings nor casts" do
    for %{entity: %{guid: guid, creature_id: id}} = dummy <- dummies(), distance <- [2.0, 15.0, 30.0] do
      players = player(dummy, 167, distance)
      CreatureViewers.add(guid, self())
      dummy = hit(dummy, 100_000)
      assert dummy.ai.state == :combat, "#{id} is not in combat"

      # Hit every 2 s for 20 s.
      Enum.reduce(0..10, dummy, fn i, c ->
        now = 100_000 + i * 2_000
        {c, casts} = CreatureCombat.tick(CreatureCombat.touch(c, @player, now), players, now)
        assert c.ai.state == :combat
        assert casts == [], "#{id} casts at #{distance} m"
        assert Map.get(c, :move) == nil, "#{id} moves at #{distance} m"
        assert c.entity.position == dummy.entity.position
        c
      end)

      refute :server_entity_command in told(), "the client is told to move or turn #{id}"
      CreatureViewers.remove(guid, self())
    end
  end

  # The model has a look for the prop state a unit is put in as it leaves combat (State0): the broken dummy. In a
  # client the dummy was gone, but for its foot, once the player had left the fight.
  test "a dummy no longer hit lets the player go after the threat timeout, whole, and is at full health again" do
    for %{entity: %{guid: guid, creature_id: id}} = dummy <- dummies() do
      CreatureViewers.add(guid, self())
      full = dummy.entity.max_health
      players = player(dummy, 167, 5.0)
      dummy = put_in(hit(dummy, 100_000).entity.health, full - 5_000)

      {still, _} = CreatureCombat.tick(CreatureCombat.touch(dummy, @player, 100_000), players, 101_000)
      assert still.ai.state == :combat
      assert still.entity.health == full - 5_000

      late = 100_000 + CreatureCombat.threat_timeout_ms() + 1_000

      done =
        Enum.reduce(0..4, still, fn i, c -> elem(CreatureCombat.tick(c, players, late + i * 500), 0) end)

      assert done.ai.state == :idle, "#{id} is #{done.ai.state}"
      assert done.ai.threat_table == %{}
      assert done.entity.health == full
      told = told()
      assert ServerEntityHealthUpdate.opcode() in told
      refute ServerEntityStandState.opcode() in told, "#{id} is put in another stance: its model breaks"
      refute :server_entity_command in told, "the client is told to move or turn #{id}"
      CreatureViewers.remove(guid, self())
      assert done.entity.position == dummy.entity.position
    end
  end

  test "a destroyed dummy stands again after 10 s" do
    for dummy <- dummies(), do: assert(dummy.spawn_def.respawn_time_ms == 10_000)
  end

  # The cities' captured Holo-Targets are on the designed passive list and stay as they are.
  test "a Holo-Target that is no training dummy still does not fight" do
    for id <- [65_803, 65_805, 65_806] do
      assert SceneProps.passive?(id)
      city = decor_unit(id)
      refute CreatureCombat.combatant?(%{city | spawn_def: Map.delete(city.spawn_def, :training_dummy)})
      assert CreatureCombat.combatant?(city)
    end
  end

  test "the Target Dummy has the home owner's level, within its Creature2's 6 to 50" do
    assert target_dummy(1).entity.level == 6
    assert target_dummy(27).entity.level == 27
    assert target_dummy(50).entity.level == 50
    assert {10, _, level} = List.keyfind(said_to_client(target_dummy(27)).stats, 10, 0)
    assert trunc(level) == 27
    # A home without an owner's level (a guild's): one of the row's own.
    assert target_dummy(nil).entity.level in 6..50
    assert target_dummy().entity.creature_id == @target_dummy
  end
end

defmodule BezgelorWorld.Zone.FigmentAttackTest do
  @moduledoc """
  The Esper's Figment AMP (41587), text 364188: "... manifest a $(creature=40202) that deals
  $(eff=94422.input0pct) magic damage per second for $(eff=93951.durationMS)s". Effect 94422 is the
  damage row of "Esper - Figment - Auto Attack - Tier 1" (41906). The Figment swung its model's
  attack instead (Shadow Peep's 4495), at the 2.5 s creatures' minimum (#2911, #1127).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorCore.Entity
  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures, Instance, Pets}

  @owner 0x2000_0001
  @figment_summon 41_775
  @figment 40_202
  @figment_attack 41_906
  @figment_damage 94_422
  @swarm_summon 55_674
  @swarm_attack 55_682
  @artillerybot_summon 42_814
  @artillerybot_attack 34_521
  # "[AUTO-ATTACK](ct) Shadow Peep - Auto-Attack #1", the attack of the Figment's model.
  @shadow_peep_attack 4_495
  @tick 250

  defp state do
    entity = %Entity{
      guid: @owner,
      type: :player,
      position: {100.0, 0.0, 100.0},
      rotation: {0.0, 0.0, 0.0},
      level: 20
    }

    %{
      zone_creatures: Creatures.new(1),
      creature_casters: %{},
      entities: %{@owner => entity},
      player_info: %{@owner => %{connection: self(), character: %{faction_id: 166}, pets: %{}}}
    }
  end

  # Summon with the client's own SummonPet row, a hostile creature `distance` m ahead as the target.
  defp fight(spell4_id, distance) do
    effect = Enum.find(Store.get_spell4_effects(spell4_id), &(&1.effectType == 98))
    state = Pets.summon(state(), @owner, %{effect: effect, spell4_id: spell4_id})

    {{:ok, foe}, zone_creatures} =
      Creatures.spawn_dynamic(state.zone_creatures, %{
        creature_id: 2,
        position: [100.0, 0.0, 100.0 - distance],
        faction1: 281,
        faction2: 281,
        stat_overrides: [%{stat_id: 10, value: 20.0}]
      })

    put_in(%{state | zone_creatures: zone_creatures}.player_info[@owner][:target], foe)
  end

  # The pet's attacks over `ms` of zone ticks: `[{ms since the first tick, spell4_id}]`.
  defp swings(state, ms) do
    start = System.monotonic_time(:millisecond)

    {state, swings} =
      Enum.reduce(0..div(ms, @tick), {state, []}, fn n, {state, acc} ->
        {state, casts} = Pets.tick(state, start + n * @tick)
        {state, acc ++ for({_pet, %{spell4_id: id}} <- casts, do: {n * @tick, id})}
      end)

    {state, swings}
  end

  test "the Figment attacks with its own spell, the one its tooltip's damage row belongs to" do
    assert @figment_damage in Enum.map(Store.get_spell4_effects(@figment_attack), & &1.id)
    assert Pets.pet_attack(@figment_summon) == @figment_attack
  end

  test "the Figment attacks once a second: ten times in the tooltip's 10 s" do
    {_state, swings} = @figment_summon |> fight(4.0) |> swings(9_750)
    assert swings == for(n <- 0..9, do: {n * 1_000, @figment_attack})
  end

  test "it attacks from its spell's 30 m, without running to its model's 5 m" do
    {_state, swings} = @figment_summon |> fight(20.0) |> swings(2_000)
    assert Enum.map(swings, &elem(&1, 0)) == [0, 1_000, 2_000]
  end

  test "it is gone, and attacks no more, when its SummonPet row's 12 s are over" do
    {state, swings} = @figment_summon |> fight(4.0) |> swings(15_000)
    assert state.player_info[@owner].pets == %{}
    assert swings |> List.last() |> elem(0) < 12_250
  end

  test "without a target it attacks nothing" do
    state = put_in(fight(@figment_summon, 4.0).player_info[@owner][:target], nil)
    assert {_state, []} = swings(state, 5_000)
  end

  test "other pets keep the creatures' minimum interval of 2.5 s" do
    for {summon, attack} <- [
          {@swarm_summon, @swarm_attack},
          {@artillerybot_summon, @artillerybot_attack}
        ] do
      {_state, swings} = summon |> fight(4.0) |> swings(7_500)
      assert Enum.map(swings, &elem(&1, 0)) == [0, 2_500, 5_000, 7_500], "summon #{summon}"
      assert {0, attack} == hd(swings)
    end
  end

  test "a creature of the Figment's kind that is no pet keeps its model's attack" do
    assert hd(CreatureCombat.auto_attacks(@figment)) == @shadow_peep_attack
  end

  @tag timeout: 60_000
  test "in a zone, the Figment's hits land on its owner's target about once a second" do
    {zone, world_id} = start_zone()
    position = {1000.0, 10.0, 1000.0}
    player = enter_player(zone, 1, position: position, class: 3, level: 50, health: 100_000)
    foe = spawn_creature(world_id, ahead(position, 0.0, 4.0), health: 10_000_000, level: 50)
    :ok = Instance.set_target(zone, player, foe)

    cast(zone, player, {:spell4, @figment_summon}, foe)
    pet = eventually(fn -> Pets.pet_of(zone_state(zone), player, @figment_summon) end)
    assert creature(zone, pet).entity.creature_id == @figment

    attacks =
      for {:server_spell_start, data} <- collect(9_500, 1) do
        {:ok, _cast_id, reader} = PacketReader.read_uint32(PacketReader.new(data))
        {:ok, spell4_id, _} = PacketReader.read_bits(reader, 18)
        spell4_id
      end

    # Ten are due; a late tick may cost one or two.
    assert Enum.count(attacks, &(&1 == @figment_attack)) in 8..10,
           "the zone cast #{inspect(attacks)}"

    refute @shadow_peep_attack in attacks
    # The player cast nothing at it: the damage is the pet's.
    assert creature(zone, foe).entity.health < 10_000_000
  end
end

defmodule BezgelorWorld.Spell.OnDeathEffectsTogetherTest do
  @moduledoc """
  Every on-death effect of a player (DelayDeath, Spell4Effects type 121, mode 2) goes off at the blow that kills, once, and
  the player dies once, after the longest of their holds. Only the one put on first went off: an Esper with Cheat Death and
  From the Grave lost one of them.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Amps
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @delay_death_entry 10
  @at {1000.0, 10.0, 1000.0}

  @cheat_death 57_227
  @from_the_grave 57_806
  @final_salvo 56_710
  @self_destruct 82_097
  @greater_good 82_100
  @to_the_pain 59_176

  # What each casts, and its hold in ms.
  @casts %{
    @cheat_death => {57_234, 6_000},
    @from_the_grave => {57_807, 250},
    @final_salvo => {61_169, 0},
    @self_destruct => {82_098, 10},
    @greater_good => {82_101, 250}
  }

  # {class, the effects in the order they were put on}
  @players [
    {3, [@cheat_death, @from_the_grave]},
    {3, [@from_the_grave, @cheat_death]},
    {3, [@cheat_death, @from_the_grave, @self_destruct]},
    {3, [@self_destruct, @from_the_grave]},
    {7, [@final_salvo, @greater_good]},
    {7, [@greater_good, @final_salvo]},
    {7, [@self_destruct, @final_salvo]},
    {1, [@self_destruct]},
    {1, [@greater_good]},
    {3, [@from_the_grave]},
    {7, [@final_salvo]}
  ]

  setup do
    {zone, _world} = start_zone()
    {:ok, zone: zone}
  end

  defp auras(zone, guid), do: Map.values(zone_state(zone).player_info[guid][:auras] || %{})

  defp holds?(zone, guid, spell4_id),
    do: Enum.any?(auras(zone, guid), &(&1.spell4_id == spell4_id))

  defp kill(zone, guid), do: Instance.death_admin(zone, guid, :kill)

  # A player with the effects, and an injured ally 4 m off who sees what is sent.
  defp pair(zone, id, class, effects) do
    ally = enter_player(zone, id, class: 1, level: 50, health: 10_000, position: @at)
    :ok = Instance.update_entity(zone, ally, &%{&1 | health: 2_000})

    player =
      enter_player(zone, id + 1,
        class: class,
        level: 50,
        health: 10_000,
        position: ahead(@at, 0.0, 4.0)
      )

    for spell4_id <- effects do
      cast(zone, player, {:spell4, spell4_id}, player)
      eventually(fn -> holds?(zone, player, spell4_id) end)
    end

    flush_sent()
    {player, ally}
  end

  defp started(packets),
    do: for({:server_spell_start, bin} <- packets, do: SpellPacketDecode.start(bin).spell4_id)

  # The spells that the DelayDeath entries of the combat log name.
  defp logged(packets) do
    for {:server_combat_log, <<_::2, @delay_death_entry::6, _::binary>> = bin} <- packets do
      {:ok, _type, r} = PacketReader.read_bits(PacketReader.new(bin), 6)
      {:ok, _holder, r} = PacketReader.read_uint32(r)
      {:ok, _target, r} = PacketReader.read_uint32(r)
      {:ok, spell4_id, _} = PacketReader.read_bits(r, 18)
      spell4_id
    end
  end

  for {{class, effects}, i} <- Enum.with_index(@players) do
    test "class #{class} with #{inspect(effects)}: each goes off once, and one death", %{
      zone: zone
    } do
      effects = unquote(effects)
      id = 7_890_000 + unquote(i) * 10
      {player, _ally} = pair(zone, id, unquote(class), effects)
      spells = Enum.map(effects, &elem(@casts[&1], 0))
      hold = effects |> Enum.map(&elem(@casts[&1], 1)) |> Enum.max()

      killed_at = System.monotonic_time(:millisecond)
      kill(zone, player)

      # A second blow in the hold changes nothing.
      if hold >= 250 do
        kill(zone, player)
        assert player(zone, player).health > 0, "died before the longest hold was over"
      end

      packets =
        if hold > 1_000 do
          early = collect(hold - 800, id)
          assert player(zone, player).health > 0, "died before the longest hold was over"
          early ++ collect(1_300, id)
        else
          collect(900, id)
        end

      assert player(zone, player).health == 0,
             "alive #{System.monotonic_time(:millisecond) - killed_at} ms after the blow, with a hold of #{hold} ms"

      assert logged(packets) == effects, "told of #{inspect(logged(packets))}"

      assert packets |> started() |> Enum.filter(&(&1 in spells)) == spells,
             "started #{inspect(started(packets))}"

      refute Map.has_key?(zone_state(zone).player_info[player], :pending_death)

      for spell4_id <- effects,
          do:
            assert(
              holds?(zone, player, spell4_id),
              "#{spell4_id} did not stay for the next death"
            )
    end
  end

  test "From the Grave heals the ally at the blow while Cheat Death holds the Esper", %{
    zone: zone
  } do
    {esper, ally} = pair(zone, 7_891_000, 3, [@cheat_death, @from_the_grave])
    kill(zone, esper)

    assert eventually(
             fn -> player(zone, ally).health > 5_000 end,
             1_000,
             "the ally was not healed"
           )

    assert player(zone, esper).health > 0
  end

  test "Final Salvo and Greater Good each give the ally their absorb", %{zone: zone} do
    {player, ally} = pair(zone, 7_891_010, 7, [@final_salvo, @greater_good])
    kill(zone, player)
    assert eventually(fn -> holds?(zone, ally, 61_169) and holds?(zone, ally, 82_101) end)
  end

  test "an Esper of level 50 can take Cheat Death (409) and From the Grave (489) together" do
    # (3 and 8 power of Utility open the ring of Cheat Death; 3 of Support and Utility that of From the Grave)
    amps = [377, 378, 975, 388, 398, 409] ++ [379, 380, 381, 489]
    assert Amps.validate(amps, %{class: 3, level: 50, bonus_power: 0, unlocked: []}) == :ok

    assert for(id <- [409, 489], {:ok, amp} = Amps.get(id), do: amp.spell4IdAugment) == [
             @cheat_death,
             @from_the_grave
           ]
  end

  # To the Pain has no hold, so nothing but its own rule keeps it from saving again before its marker (41138) is up.
  test "a blow in the second in which To the Pain is spent sets the rune off and kills", %{
    zone: {world_id, instance} = zone
  } do
    id = 7_891_020
    {warrior, _ally} = pair(zone, id, 1, [@greater_good, @to_the_pain])
    saved_at = System.monotonic_time(:millisecond)
    kill(zone, warrior)
    assert eventually(fn -> player(zone, warrior).health > 4_000 end)
    assert logged(collect(100, id)) == [@to_the_pain]

    :sys.replace_state(GenServer.whereis(Instance.via_tuple(world_id, instance)), fn state ->
      update_in(
        state.player_info[warrior].auras,
        &Map.reject(&1, fn {_, a} -> a.spell4_id == 41_138 end)
      )
    end)

    kill(zone, warrior)
    assert System.monotonic_time(:millisecond) - saved_at < 1_000, "too slow to test the second"
    packets = collect(900, id)
    assert logged(packets) == [@greater_good]
    assert 82_101 in started(packets)
    assert player(zone, warrior).health == 0
  end
end

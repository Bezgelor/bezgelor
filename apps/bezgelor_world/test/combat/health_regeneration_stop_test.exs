defmodule BezgelorWorld.Combat.HealthRegenerationStopTest do
  @moduledoc """
  A UnitPropertyModifier of HealthRegenMultiplier (UnitProperty2 8) with no value stops the health a player regains out
  of combat, as long as it lasts: it is the only row of "Regeneration to Zero" (60876) and one of "QA - Shut off
  regeneration" (72823). To the Pain's drain (41137, row 147918) has one for its 10 s, and the hazards' "Health
  Regen Debuff" (40192, 40375) for 8 s. The tests read the health the client is sent.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @max 10_000
  # A tick of regeneration at this maximum, every 250 ms.
  @tick 50
  # A second's share of To the Pain's drain, 2.5 %.
  @drain 250

  defp warrior(id, health) do
    {zone, _world_id} = start_zone()
    guid = enter_player(zone, id, class: 1, level: 50, health: @max)
    if health < @max, do: set_player_health(zone, guid, health)
    flush_sent()
    {zone, guid}
  end

  defp auras(zone, guid), do: Map.values(zone_state(zone).player_info[guid][:auras] || %{})
  defp has?(zone, guid, spell4), do: Enum.any?(auras(zone, guid), &(&1.spell4_id == spell4))

  defp healths(packets) do
    for {:server_player_health_update, bin} <- packets do
      {:ok, _unit, r} = bin |> PacketReader.new() |> PacketReader.read_uint32()
      {:ok, health, _} = PacketReader.read_uint32(r)
      health
    end
  end

  # What each health the client is sent adds to the one before.
  defp steps(healths),
    do: healths |> Enum.chunk_every(2, 1, :discard) |> Enum.map(fn [a, b] -> b - a end)

  test "To the Pain's drain takes a quarter of the health in 10 s, none of it regained, and regeneration goes on after it" do
    {zone, guid} = warrior(6_101, 6_000)
    cast(zone, guid, {:spell4, 41_137}, guid)
    eventually(fn -> has?(zone, guid, 41_137) end)
    flush_sent()

    told = healths(collect(13_000, 6_101))
    drains = Enum.count(steps(told), &(&1 == -@drain)) + 1
    {during, after_it} = Enum.split(told, 10)

    assert Enum.all?(steps(during), &(&1 == -@drain)),
           "health came back during the drain: #{inspect(steps(told))}"

    assert drains == 10

    assert after_it != [] and Enum.all?(steps(after_it), &(&1 == @tick)),
           "no regeneration after it: #{inspect(told)}"
  end

  for {name, spell} <- [
        {"the debuff of mines and avalanches", 40_192},
        {"the poison barrels' debuff", 40_375}
      ] do
    @spell spell
    test "#{name} (#{spell}) stops it for 8 s" do
      {zone, guid} = warrior(6_102, 1_000)
      assert healths(collect(800, 6_102)) != [], "the player did not regenerate before it"

      cast(zone, guid, {:spell4, @spell}, guid)
      eventually(fn -> has?(zone, guid, @spell) end)
      flush_sent()

      assert healths(collect(6_000, 6_102)) == []
      eventually(fn -> not has?(zone, guid, @spell) end)
      flush_sent()
      assert [_ | _] = healths(collect(1_000, 6_102))
    end
  end

  test "a hazard's poison without an end (50276) stops it until it is taken off" do
    {zone, guid} = warrior(6_103, 1_000)
    cast(zone, guid, {:spell4, 50_276}, guid)
    eventually(fn -> has?(zone, guid, 50_276) end)
    flush_sent()
    assert healths(collect(2_000, 6_103)) == []

    {world_id, instance} = zone

    :sys.replace_state(Instance.via_tuple(world_id, instance), fn state ->
      update_in(
        state.player_info[guid].auras,
        &Map.reject(&1, fn {_, a} -> a.spell4_id == 50_276 end)
      )
    end)

    assert [_ | _] = healths(collect(1_000, 6_103))
  end

  test "a row with a value (5426, regeneration tripled) and Sprint's own row stop nothing" do
    for {id, spell} <- [{6_104, 5_426}, {6_105, 1_316}] do
      assert Enum.any?(Store.get_spell4_effects(spell), &(&1.effectType == 11))
      {zone, guid} = warrior(id, 1_000)
      cast(zone, guid, {:spell4, spell}, guid)
      eventually(fn -> has?(zone, guid, spell) end)
      flush_sent()
      assert [_, _ | _] = told = healths(collect(1_500, id))
      assert Enum.all?(steps(told), &(&1 == @tick))
    end
  end
end

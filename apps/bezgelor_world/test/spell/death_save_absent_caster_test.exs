defmodule BezgelorWorld.Spell.DeathSaveAbsentCasterTest do
  @moduledoc """
  A death save (DelayDeath, Spell4Effects type 121) that someone else put on a player goes off whether its caster is
  alive, dead or out of the zone. The spell the save casts is what heals the player, takes the save off and puts
  "Recently Saved" on. With the Medic dead or gone it was not cast: a player with Mending Probes at their eighth tier
  (60177) could not be killed for the whole 12 s.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @recently_saved 77_637

  # {ability, its spell with the save, class, hold in ms, marker, does the save heal?}
  @saves [
    {"Mending Probes", 60_177, 4, 250, @recently_saved, true},
    {"Astral Infusion", 49_737, 7, 2_000, @recently_saved, true},
    {"Astral Infusion, surged", 54_725, 7, 2_000, @recently_saved, true},
    # Rows alone: no player has these saves. Regenerative Pulse's button (51699, 51718) has none, and nothing casts
    # 51709, the charged version's spell that casts these two. They stand for a save with a marker and no heal.
    {"the unused row of a charged Regenerative Pulse - 2", 51_727, 7, 2_000, 73_184, false},
    {"the unused row of a charged Regenerative Pulse - 3", 51_736, 7, 2_000, 73_184, false}
  ]

  setup do
    {zone, _world} = start_zone()
    {:ok, zone: zone}
  end

  defp auras(zone, guid), do: Map.values(zone_state(zone).player_info[guid][:auras] || %{})
  defp save(zone, guid), do: Enum.find(auras(zone, guid), & &1[:delay_death])
  defp kill(zone, guid), do: Instance.death_admin(zone, guid, :kill)

  # A healer whose `spell4_id` has put its save on an ally in front of them.
  defp saved_pair(zone, id, spell4_id, class) do
    at = {1000.0, 10.0, 1000.0}
    healer = enter_player(zone, id, class: class, level: 50, health: 10_000, position: at)
    # (Astral Infusion saves its Spellslinger too, unless they were saved not long ago)
    cast(zone, healer, {:spell4, @recently_saved}, healer)

    assert eventually(fn ->
             Enum.any?(auras(zone, healer), &(&1.spell4_id == @recently_saved))
           end)

    ahead = ahead(at, 0.0, 5.0)
    ally = enter_player(zone, id + 1, class: 1, level: 50, health: 10_000, position: ahead)
    cast(zone, healer, {:spell4, spell4_id}, ally)
    assert eventually(fn -> save(zone, ally) end).caster_guid == healer
    {healer, ally}
  end

  defp away(_zone, _healer, :alive), do: :ok

  defp away(zone, healer, :dead) do
    kill(zone, healer)
    assert player(zone, healer).health == 0
  end

  defp away(zone, healer, :gone), do: Instance.leave(zone, healer)

  for {{name, spell4_id, class, hold, marker, heals?}, i} <- Enum.with_index(@saves),
      {how, j} <- Enum.with_index([:alive, :dead, :gone]) do
    test "#{name} (#{spell4_id}) goes off with its caster #{how}", %{zone: zone} do
      {healer, ally} =
        saved_pair(
          zone,
          7_710_000 + unquote(i) * 100 + unquote(j) * 10,
          unquote(spell4_id),
          unquote(class)
        )

      away(zone, healer, unquote(how))

      kill(zone, ally)
      assert player(zone, ally).health > 0

      assert eventually(fn ->
               Enum.any?(auras(zone, ally), &(&1.spell4_id == unquote(marker)))
             end),
             "the save put no marker #{unquote(marker)} on"

      if unquote(heals?),
        do: assert(eventually(fn -> player(zone, ally).health > 1 end), "the save healed nothing")

      # Mending Probes' detonation takes the probes, and the save with them. The others run out by their own time.
      if unquote(spell4_id) == 60_177,
        do:
          assert(
            eventually(fn -> save(zone, ally) == nil end),
            "the probes are still on after the save"
          )

      if unquote(hold) < 1_000 do
        Process.sleep(unquote(hold) + 100)
        kill(zone, ally)
        assert player(zone, ally).health == 0, "a second killing blow did not kill"
      end
    end
  end

  test "the save keeps its caster without the zone's creature lookup", %{zone: zone} do
    {healer, ally} = saved_pair(zone, 7_740_000, 60_177, 4)
    assert %{guid: ^healer} = copy = save(zone, ally).delay_death.caster

    refute is_map_key(copy, :creature_near?),
           "the copy holds a function with the zone's whole creature table"
  end

  test "the detonation heals the same with the Medic alive, dead or gone", %{zone: zone} do
    # (the lowest of several, so that a critical heal does not count)
    healed =
      for {how, j} <- Enum.with_index([:alive, :dead, :gone]) do
        for k <- 1..6 do
          {healer, ally} = saved_pair(zone, 7_720_000 + j * 100 + k * 2, 60_177, 4)
          away(zone, healer, how)
          kill(zone, ally)
          eventually(fn -> save(zone, ally) == nil and player(zone, ally).health > 1 end)
          player(zone, ally).health
        end
        |> Enum.min()
      end

    assert [same, same, same] = healed
  end

  test "a Medic who dies in the same moment as the save leaves no lasting one", %{
    zone: {world_id, instance} = zone
  } do
    {healer, ally} = saved_pair(zone, 7_730_000, 60_177, 4)
    zone_pid = GenServer.whereis(Instance.via_tuple(world_id, instance))
    :ok = :sys.suspend(zone_pid)

    for {guid, n} <- [{ally, 1}, {healer, 2}] do
      Task.start(fn -> kill(zone, guid) end)
      eventually(fn -> Process.info(zone_pid, :message_queue_len) |> elem(1) >= n end)
    end

    :ok = :sys.resume(zone_pid)
    eventually(fn -> player(zone, healer).health == 0 end)

    blows =
      Enum.find(1..6, fn _ ->
        Process.sleep(350)
        kill(zone, ally)
        player(zone, ally).health == 0
      end)

    assert blows in 1..2, "killing blows after the first until the ally died: #{inspect(blows)}"
  end
end

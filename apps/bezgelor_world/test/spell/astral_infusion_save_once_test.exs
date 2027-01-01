defmodule BezgelorWorld.Spell.AstralInfusionSaveOnceTest do
  @moduledoc """
  Astral Infusion at its eighth tier (49737, surged 54725) saves each of its targets from death once: its DelayDeath rows
  (205008, 205009) are of mode 1, used up as they save. They stayed on, so a target under constant killing blows lived
  for 6 s. What else the spell put on goes on, and so does the buff that the client shows.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @recently_saved 77_637
  @at {1_000.0, 10.0, 1_000.0}
  @removals [:server_spell_buff_remove, :server_spell_buff_remove_single]

  # {name, spell, its save's row, the rows that stay: the healing and the three of the Defense}
  @spells [
    {"Astral Infusion", 49_737, 205_008, [118_056, 205_018, 205_021, 205_024]},
    {"Astral Infusion, surged", 54_725, 205_009, [129_877, 205_029, 205_034, 205_039]}
  ]

  setup do
    {zone, _world} = start_zone()
    {:ok, zone: zone}
  end

  defp auras(zone, guid), do: Map.values(zone_state(zone).player_info[guid][:auras] || %{})
  defp save(zone, guid), do: Enum.find(auras(zone, guid), & &1[:delay_death])
  defp marked?(zone, guid), do: Enum.any?(auras(zone, guid), &(&1.spell4_id == @recently_saved))
  defp kill(zone, guid), do: Instance.death_admin(zone, guid, :kill)
  defp health(zone, guid), do: player(zone, guid).health

  defp rows(zone, guid, spell4_id),
    do: for(a <- auras(zone, guid), a.spell4_id == spell4_id, do: a.effect_id) |> Enum.sort()

  defp slinger(zone, id),
    do: enter_player(zone, id, class: 7, level: 50, health: 10_000, position: @at)

  defp ally(zone, id),
    do:
      enter_player(zone, id, class: 1, level: 50, health: 10_000, position: ahead(@at, 0.0, 5.0))

  defp infuse(zone, healer, ally, spell4_id) do
    cast(zone, healer, {:spell4, spell4_id}, ally)
    eventually(fn -> save(zone, ally) end)
  end

  for {{name, spell4_id, save_row, kept}, i} <- Enum.with_index(@spells) do
    @spell4_id spell4_id
    @save_row save_row
    @kept kept
    @id 7_810_000 + i * 1_000

    for {how, j} <- Enum.with_index([:alive, :dead, :gone]) do
      test "#{name} saves once and holds for 2 s with its caster #{how}", %{zone: zone} do
        healer = slinger(zone, @id + unquote(j) * 10)
        ally = ally(zone, @id + unquote(j) * 10 + 1)
        # (a Spellslinger saved not long ago gets no save, and dies of one blow)
        cast(zone, healer, {:spell4, @recently_saved}, healer)
        eventually(fn -> marked?(zone, healer) end)
        assert infuse(zone, healer, ally, @spell4_id).effect_id == @save_row

        case unquote(how) do
          :alive -> :ok
          :dead -> kill(zone, healer)
          :gone -> Instance.leave(zone, healer)
        end

        saved_at = System.monotonic_time(:millisecond)
        kill(zone, ally)
        assert save(zone, ally) == nil, "the save is still on after it saved"

        assert rows(zone, ally, @spell4_id) == Enum.sort(@kept),
               "the rest of the spell went with the save"

        assert eventually(fn -> marked?(zone, ally) and health(zone, ally) > 1 end), "no heal"

        Process.sleep(700)
        kill(zone, ally)
        assert health(zone, ally) > 0, "the hold ended with the save"

        Process.sleep(max(saved_at + 2_200 - System.monotonic_time(:millisecond), 0))
        kill(zone, ally)
        assert health(zone, ally) == 0, "the same Astral Infusion saved twice"
      end
    end

    test "#{name}: the client keeps its buff until its time is up", %{zone: zone} do
      healer = slinger(zone, @id + 100)
      ally = ally(zone, @id + 101)
      %{cast_id: cast_id} = infuse(zone, healer, ally, @spell4_id)
      flush_sent()

      removed = fn packets ->
        for {op, <<^cast_id::little-32, rest::binary>>} <- packets,
            op in @removals,
            <<unit::little-32>> = binary_part(rest, byte_size(rest) - 4, 4),
            unit == ally,
            do: op
      end

      kill(zone, ally)
      assert save(zone, ally) == nil

      assert removed.(collect(2_000, @id + 101)) == [],
             "the buff was taken off the client at the save"

      assert rows(zone, ally, @spell4_id) == Enum.sort(@kept)

      # (the one removal of the whole buff, as its time runs out)
      assert removed.(collect(3_500, @id + 101)) == [:server_spell_buff_remove_single]
      assert rows(zone, ally, @spell4_id) == []
    end

    test "#{name}: the Spellslinger and the ally each have a save of their own", %{zone: zone} do
      healer = slinger(zone, @id + 200)
      ally = ally(zone, @id + 201)
      infuse(zone, healer, ally, @spell4_id)
      assert save(zone, healer)

      kill(zone, ally)
      assert save(zone, ally) == nil
      assert save(zone, healer), "the ally's save used up the Spellslinger's"

      kill(zone, healer)
      assert save(zone, healer) == nil
      assert health(zone, healer) > 0 and health(zone, ally) > 0
      assert eventually(fn -> marked?(zone, healer) and marked?(zone, ally) end)
      assert eventually(fn -> health(zone, healer) > 1 and health(zone, ally) > 1 end)

      Process.sleep(2_200)
      for unit <- [ally, healer], do: kill(zone, unit)
      assert {health(zone, ally), health(zone, healer)} == {0, 0}
    end

    test "#{name}: another one while Recently Saved runs gives no save", %{zone: zone} do
      [first, second] = for k <- [0, 2], do: slinger(zone, @id + 300 + k)
      ally = ally(zone, @id + 301)
      # (the spell takes the most injured ally)
      :ok = Instance.update_entity(zone, ally, &%{&1 | health: 2_000})
      infuse(zone, first, ally, @spell4_id)
      kill(zone, ally)
      assert eventually(fn -> marked?(zone, ally) end)

      :ok = Instance.update_entity(zone, ally, &%{&1 | health: 2_000})
      cast(zone, second, {:spell4, @spell4_id}, ally)

      assert eventually(fn ->
               Enum.any?(
                 auras(zone, ally),
                 &(&1.spell4_id == @spell4_id and &1.caster_guid == second)
               )
             end)

      assert save(zone, ally) == nil
      Process.sleep(2_200)
      kill(zone, ally)
      assert health(zone, ally) == 0
    end
  end
end

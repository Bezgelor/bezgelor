defmodule BezgelorWorld.Zone.PetsLookupCostTest do
  @moduledoc """
  A pet summon's first cast does not read a client table whole, once per spell.

  `Pets.pet_attack/1` and `Pets.swing_phase/2` looked for the pet's attack by walking every Spell4
  description (three regular expressions each for the Esper's) and for its siblings by walking every
  Spell4Effect, for each summon spell the first time it was cast after a start. In the zone process
  that was 0.3 s for an Engineer's bot and 1.2 to 3 s for a Spectral Swarm tier: zone 382/13's
  spell_execute of 1,254 ms (spell 42222, 2026-12-09), 946 ms (36155), 470 ms (55674), 343 ms (55675)
  and 326 ms (56249), each the first cast of its spell. The tables are read once now, at start-up
  (`Pets.warm/0`) or at the first cast of any pet.
  """
  use ExUnit.Case, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Zone.Pets

  @moduletag timeout: 300_000

  # The tables the casts read whole (`BezgelorData.Store.list/1`), counted for the calling process.
  defp scans(fun) do
    parent = self()

    collector =
      spawn_link(fn ->
        receive do
          :stop -> send(parent, {:scans, collect([])})
        end
      end)

    :erlang.trace_pattern({BezgelorData.Store, :list, 1}, true, [:local])
    :erlang.trace(self(), true, [:call, {:tracer, collector}])

    try do
      fun.()
    after
      :erlang.trace(self(), false, [:call])
    end

    send(collector, :stop)
    assert_receive {:scans, tables}, 5_000
    tables
  end

  defp collect(acc) do
    receive do
      {:trace, _pid, :call, {BezgelorData.Store, :list, [table]}} -> collect([table | acc])
    after
      200 -> acc
    end
  end

  setup_all do
    spells = Store.list(:spells)

    engineer =
      for s <- spells,
          d = Map.get(s, :description),
          is_binary(d) and d =~ "Pet Summon - ",
          do: s.id

    esper =
      for s <- spells,
          d = Map.get(s, :description),
          is_binary(d) and d =~ ~r/Summon Pet - Tier \d/,
          do: s.id

    assert length(engineer) >= 3 and length(esper) >= 3

    # Three bots and three Spectral Swarm tiers: six different summon spells.
    %{summons: Enum.take(Enum.sort(engineer), 3) ++ Enum.take(Enum.sort(esper), 3)}
  end

  setup do
    Pets.reset()
    on_exit(&Pets.reset/0)
  end

  test "six different summon spells read the Spell4 and Spell4Effect tables once each, not once per spell",
       %{summons: summons} do
    tables =
      scans(fn ->
        for spell <- summons do
          Pets.pet_attack(spell)
          Pets.swing_phase(spell, 1)
        end
      end)

    assert Enum.count(tables, &(&1 == :spells)) <= 1
    assert Enum.count(tables, &(&1 == :spell4_effects)) <= 1
  end

  test "after warm/0 a first cast of a summon spell reads no table", %{summons: summons} do
    Pets.warm()

    assert scans(fn ->
             for spell <- summons do
               Pets.pet_attack(spell)
               Pets.swing_phase(spell, 1)
             end
           end) == []
  end

  test "the attacks and the turns are those the walk over the tables gave" do
    summons = for s <- Store.list(:spells), summon?(Map.get(s, :description)), do: s.id
    assert length(summons) > 10

    for spell <- summons do
      assert Pets.pet_attack(spell) == reference_attack(spell), "pet_attack(#{spell})"

      assert Pets.swing_phase(spell, 1) == 1 / max(reference_per_cast(spell), 2),
             "swing_phase(#{spell}, 1)"
    end
  end

  defp summon?(description) when is_binary(description),
    do: Regex.match?(~r/Pet Summon - | Summon Pet - Tier /, description)

  defp summon?(_), do: false

  # The lookups as they were (the first match in the table's order, the whole table for each spell), but
  # for the tier of a bot's attack, which is its summon's (bot_attack_tiers_test.exs);
  # only the descriptions' regular expressions are worked out once, for the test's sake.
  defp rows do
    case Process.get(:rows) do
      nil ->
        rows =
          for s <- Store.list(:spells),
              d = Map.get(s, :description) || "",
              do: {d, spaced(d), s.id}

        Process.put(:rows, rows)
        rows

      rows ->
        rows
    end
  end

  defp reference_attack(summon_spell4_id) do
    with {:ok, %{description: description}} when is_binary(description) <-
           Store.get(:spells, summon_spell4_id) do
      cond do
        match = Regex.run(~r/Pet Summon - (.+?) - (?:.* - )?Tier (\d+)$/, description) ->
          [_, name, tier] = match
          prefix = "Engineer - Pet - #{name} - "

          reference_find(fn d, _spaced ->
            String.starts_with?(d, prefix) and String.ends_with?(d, "Auto Attack - Tier #{tier}")
          end)

        match = Regex.run(~r/^Esper - (.+) - Summon Pet - Tier (\d+)$/, spaced(description)) ->
          [_, name, tier] = match
          wanted = "Esper - #{name} - Auto Attack #1 - Tier #{tier}"
          reference_find(fn _d, spaced -> spaced == wanted end)

        true ->
          nil
      end
    else
      _ -> nil
    end
  end

  defp reference_find(fun),
    do: Enum.find_value(rows(), fn {d, spaced, id} -> if fun.(d, spaced), do: id end)

  defp spaced(description),
    do:
      description
      |> String.replace(~r/\s*-\s*/, " - ")
      |> String.replace(~r/\s+/, " ")
      |> String.trim()

  defp reference_per_cast(summon_spell4_id) do
    proxies =
      Process.get(:proxies) ||
        (fn ->
           p = Enum.filter(Store.list(:spell4_effects), &(Map.get(&1, :effectType) == 26))
           Process.put(:proxies, p)
           p
         end).()

    proxies
    |> Enum.filter(&(Map.get(&1, :dataBits00) == summon_spell4_id))
    |> Enum.frequencies_by(&Map.get(&1, :spellId))
    |> Map.values()
    |> Enum.max(fn -> 1 end)
  end
end

defmodule BezgelorWorld.Spell.PhantomLifeTest do
  @moduledoc """
  A Phantom of Spectral Swarm dies 9 s after its summon, at every tier (Spell4 77094: docs/design/designed-values.md), and
  goes when its 10 s are up. Only tier 8's explodes. Those of the other tiers lived and bit for the full 10 s.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Spell.DesignedLinks
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @at {1000.0, 10.0, 1000.0}
  @explosion 55_715
  # {tier, the ability's spell, its summon}
  @tiers [{0, 36_200, 33_353} | for(n <- 1..8, do: {n, 55_665 + n, 55_673 + n})]

  test "the spells are those of Spectral Swarm's tiers, and each summon's pet dies at 9 s" do
    for {tier, ability, summon} <- @tiers do
      {:ok, spell} = BezgelorData.Store.get(:spells, ability)
      assert spell.description == "Esper - Spectral Swarm - Tier #{tier + 1}"

      assert Enum.count(
               BezgelorData.Store.get_spell4_effects(ability),
               &(&1.dataBits00 == summon)
             ) == 3

      assert DesignedLinks.life_end_ms(summon) == 9_000, "tier #{tier}"
    end

    # The Geist, the Figment and a bot.
    for summon <- [32_944, 41_775, 42_814], do: assert(DesignedLinks.life_end_ms(summon) == nil)
  end

  # {ms since the cast, opcode, data} of what the owner is sent, for `ms`.
  defp timeline(id, from, ms, acc \\ []) do
    left = from + ms - System.monotonic_time(:millisecond)

    receive do
      {:sent, ^id, opcode, data} ->
        timeline(id, from, ms, [{System.monotonic_time(:millisecond) - from, opcode, data} | acc])
    after
      max(left, 0) -> Enum.reverse(acc)
    end
  end

  for {tier, ability, _summon} <- @tiers do
    test "tier #{tier}: the client sees three Phantoms die at 9 s and go at 10 s" do
      {zone, world_id} = start_zone()
      id = 7_960_000 + unquote(tier) * 10
      {entity, character, conn} = entrant(id, class: 3, level: 50, health: 100_000, position: @at)
      :ok = Instance.enter(zone, entity, character, conn)
      owner = entity.guid
      foe = spawn_creature(world_id, {1000.0, 10.0, 996.0}, health: 500_000_000, level: 3)
      Instance.set_target(zone, owner, foe)

      from = System.monotonic_time(:millisecond)

      Instance.cast_spell(zone, owner, %{
        spell4_id: unquote(ability),
        target_id: foe,
        user_initiated: false
      })

      pets = fn ->
        zone_state(zone).player_info[owner] |> Map.get(:pets, %{}) |> Map.keys() |> Enum.sort()
      end

      phantoms = eventually(fn -> length(pets.()) == 3 && pets.() end)
      for phantom <- phantoms, do: :ok = CreatureViewers.add(phantom, conn)
      on_exit(fn -> CreatureViewers.remove_all(conn) end)

      sent = timeline(id, from, 11_000)
      assert pets.() == []

      deaths =
        for {at, :server_entity_death_state, <<guid::little-32, _::binary>>} <- sent,
            guid in phantoms,
            do: {guid, at}

      assert Enum.sort(for {guid, _} <- deaths, do: guid) == phantoms, "died: #{inspect(deaths)}"

      gone =
        for {at, :server_entity_destroy, <<guid::little-32, _::binary>>} <- sent,
            guid in phantoms,
            do: {guid, at}

      assert Enum.sort(for {guid, _} <- gone, do: guid) == phantoms, "gone: #{inspect(gone)}"

      # (tier 8: its explosion holds the death for 0.5 s)
      {first, last} = if unquote(tier) == 8, do: {9_450, 9_950}, else: {8_950, 9_500}
      for {_, at} <- deaths, do: assert(at in first..last, "a Phantom died at #{at} ms")
      for {_, at} <- gone, do: assert(at in 9_950..10_700, "a Phantom went at #{at} ms")

      starts =
        for {at, :server_spell_start, bin} <- sent,
            start = SpellPacketDecode.start(bin),
            start.caster_id in phantoms do
          {at, start.spell4_id, start.caster_id}
        end

      assert starts != [], "the Phantoms never bit"

      late =
        for {at, spell4_id, guid} <- starts,
            {^guid, died} <- deaths,
            at > died,
            do: {at, spell4_id}

      assert late == [], "a dead Phantom cast #{inspect(late)}"

      exploded = for {_, @explosion, guid} <- starts, do: guid
      assert Enum.sort(exploded) == if(unquote(tier) == 8, do: phantoms, else: [])
    end
  end
end

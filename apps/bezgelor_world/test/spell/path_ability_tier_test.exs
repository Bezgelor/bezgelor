defmodule BezgelorWorld.Spell.PathAbilityTierTest do
  @moduledoc """
  GitHub #2549: a path ability was cast at tier 1 whatever the path level. The Soldier's Back into
  the Fray (Spell4Base 46781) is 69661 from path level 4 and 69664 from level 14 (PathReward), whose
  cooldown is 6 minutes instead of 10.
  """
  use BezgelorDb.DataCase
  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Ability.Persistence
  alias BezgelorWorld.Path.MemoryStore
  alias BezgelorWorld.Zone.Instance

  @character_id 4_243_549
  @fray 46_781
  @tier_1 69_661
  @tier_2 69_664

  setup do
    MemoryStore.reset(@character_id)
    on_exit(fn -> MemoryStore.reset(@character_id) end)
  end

  # ServerSpellStart: cast id (32), Spell4 (18).
  defp started(packets) do
    for {:server_spell_start, data} <- packets do
      {:ok, _cast, r} = PacketReader.read_uint32(PacketReader.new(data))
      {:ok, spell4_id, _} = PacketReader.read_bits(r, 18)
      spell4_id
    end
  end

  # ServerAbilityBook: count (32), then base (18), tier (4), action set (3) each.
  defp book_tiers(data, base) do
    {:ok, count, r} = PacketReader.read_uint32(PacketReader.new(data))

    {entries, _} =
      Enum.map_reduce(1..count//1, r, fn _, r ->
        {:ok, spell4_base, r} = PacketReader.read_bits(r, 18)
        {:ok, tier, r} = PacketReader.read_bits(r, 4)
        {:ok, _set, r} = PacketReader.read_bits(r, 3)
        {{spell4_base, tier}, r}
      end)

    for {^base, tier} <- entries, do: tier
  end

  defp enter_with_path_xp(xp) do
    MemoryStore.save_entry(@character_id, %{
      path: 0,
      unlocked: true,
      total_xp: xp,
      level_rewarded: 0
    })

    {zone, _world_id} = start_zone()
    {zone, enter_player(zone, @character_id, level: 20, health: 1_000)}
  end

  # The path XP of Soldier `level` and, as the ability asks, a player below 75% health.
  defp press_with_path_xp(xp) do
    {{world, instance} = zone, player} = enter_with_path_xp(xp)

    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      update_in(state.entities[player], &%{&1 | health: 200})
    end)

    flush_sent()
    cast(zone, player, @fray, player, 1)
    started(collect(1_000))
  end

  test "at path level 4 it is the first tier" do
    assert @tier_1 in press_with_path_xp(270)
  end

  test "at path level 14 it is the second tier" do
    spells = press_with_path_xp(5_070)
    assert @tier_2 in spells
    refute @tier_1 in spells
  end

  test "the book sent again after an administrator's change has the tier the player's path is at" do
    store = Application.fetch_env(:bezgelor_world, :ability_store)
    Application.put_env(:bezgelor_world, :ability_store, :memory)
    Persistence.reset(@character_id)

    on_exit(fn ->
      Persistence.reset(@character_id)

      case store do
        {:ok, value} -> Application.put_env(:bezgelor_world, :ability_store, value)
        :error -> Application.delete_env(:bezgelor_world, :ability_store)
      end
    end)

    {{world, instance} = zone, player} = enter_with_path_xp(5_070)

    # The session's list holds the ability, as after the level that granted it.
    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      update_in(state.player_info[player].spells.abilities, &Enum.uniq(&1 ++ [@fray]))
    end)

    flush_sent()
    assert :ok = Instance.spec_admin(zone, player, {:bonus, 1, 0})

    assert [book] = for({:server_ability_book, data} <- collect(500), do: data)
    assert book_tiers(book, @fray) == [2]
  end
end

defmodule BezgelorWorld.Spell.PlayerUnitTest do
  @moduledoc """
  One player unit for every prerequisite check: `BezgelorWorld.Spell.Unit`'s
  player side carries every key `BezgelorWorld.Spell.Prerequisite`'s clauses
  read, so a condition whose key the unit lacks can't quietly read as
  `:unhandled` (which `met?/2` treats as false and so refuses a real player:
  the path-gated "SETTLER:" quests and the achievement-gated ones).

  The list beside the clauses (`Prerequisite.read_keys/0`) is checked against
  the source: a clause that pattern-matches a unit key the list doesn't name
  fails the test, and every key the list names must be on the unit
  `Unit.from_player/6` builds (`:item` and `:items` are the non-player keys a
  salvage match and a precomputed bag carry).
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorWorld.Spell.{Prerequisite, Unit}

  @source Path.expand("../../../bezgelor_world/lib/bezgelor_world/spell/prerequisite.ex", __DIR__)

  # Keys read on a unit that is not a player, built by the caller: `%{item: item}`
  # (a salvage achievement probe, Progress.Engine) and `%{items: set}` (a
  # precomputed bag). The player unit reads neither.
  @non_player_keys [:item, :items]

  # The character the player unit is built for, with every field a clause reads.
  defp character do
    %{id: 9001, level: 12, race: 3, class: 5, faction_id: 167, active_path: 2, world_id: 426, world_zone_id: 31}
  end

  # A player entity as the zone builds it (guid, placement, vitals).
  defp entity do
    %{guid: 0x2000_0001, type: :player, level: 12, position: {1.0, 2.0, 3.0}, rotation: {0.0, 0.0, 0.0}, health: 600, max_health: 600}
  end

  test "every key the clauses read is on the player unit (or a documented non-player key)" do
    unit = Unit.from_player(entity(), character(), nil, %{}, %{6 => 100.0})

    # The pattern-matched (required) keys are the ones a unit must carry: a
    # missing one makes the clause fall through to :unhandled, not just a
    # default. `:item` is the salvage match's own non-player key.
    for key <- Prerequisite.read_keys().required, key not in @non_player_keys do
      assert Map.has_key?(unit, key),
             "Prerequisite pattern-matches :#{key}, which the player unit does not provide"
    end
  end

  test "the keys listed beside the clauses cover the keys the clauses actually read" do
    {pattern, get} = source_read_keys()
    listed = all_listed_keys()

    assert MapSet.subset?(pattern, listed),
           "a condition_met?/2 clause pattern-matches #{inspect(MapSet.difference(pattern, listed))} " <>
             "but Prerequisite.read_keys/0 does not list it required"

    assert MapSet.subset?(get, listed),
           "a condition_met?/2 clause reads #{inspect(MapSet.difference(get, listed))} " <>
             "but Prerequisite.read_keys/0 does not list it"
  end

  test "a temporary faction leaves the player's base faction available to spells" do
    unit = Unit.from_player(entity(), character(), nil, %{}, %{}, %{faction: 392})
    assert %{faction: 392, base_faction: 167} = unit
  end

  test "the player facts carry the character's own fields" do
    unit = Unit.player_facts(character())

    assert %{
             level: 12,
             race: 3,
             class: 5,
             faction: 167,
             path: 2,
             world_id: 426,
             world_zone_id: 31,
             character_id: 9001
           } = unit

    assert unit.achievements == MapSet.new()
    assert unit.titles == MapSet.new()
    assert Map.get(unit, :quests) == BezgelorWorld.Quest.QuestLog.new()
  end

  defp all_listed_keys do
    %{required: required, optional: optional} = Prerequisite.read_keys()
    MapSet.new(required ++ optional)
  end

  # The unit keys the clauses of condition_met?/2 pattern-match (a `%{...}`
  # head) and ask for with `Map.get(unit, :key)`, read from the source so the
  # check follows the code.
  defp source_read_keys do
    @source
    |> File.read!()
    |> Code.string_to_quoted!()
    |> Macro.prewalk({MapSet.new(), MapSet.new()}, fn
      {:defp, _, [{:condition_met?, _, args}, [do: body]]} = node, {pattern, get} when is_list(args) ->
        pat = args |> Enum.flat_map(&pattern_keys/1) |> MapSet.new()
        {node, {MapSet.union(pattern, pat), MapSet.union(get, get_keys(body))}}

      node, sets ->
        {node, sets}
    end)
    |> elem(1)
  end

  # Map keys of a clause head pattern (the unit's map patterns, nested too).
  defp pattern_keys(pattern) do
    pattern
    |> Macro.prewalk([], fn
      {:%{}, _, pairs} = node, keys ->
        {node, Enum.flat_map(pairs, fn {key, _} -> if is_atom(key), do: [key], else: [] end) ++ keys}

      node, keys ->
        {node, keys}
    end)
    |> elem(1)
    |> MapSet.new()
  end

  defp get_keys(body) do
    body
    |> Macro.prewalk(MapSet.new(), fn
      {{:., _, [{:__aliases__, _, [:Map]}, :get]}, _, [{:unit, _, _}, key | _]}, keys when is_atom(key) ->
        {nil, MapSet.put(keys, key)}

      node, keys ->
        {node, keys}
    end)
    |> elem(1)
  end
end

defmodule BezgelorWorld.CreaturePropertiesCacheTest do
  @moduledoc """
  The kept base properties (`CreatureProperties.properties/2`) are those worked out afresh, and they are
  dropped when the data is loaded again.
  """
  use ExUnit.Case, async: false

  alias BezgelorData.{Derived, Store}
  alias BezgelorWorld.CreatureProperties
  alias BezgelorWorld.Zone.Creatures

  @base_health 7

  # (`Store.reload/0`, with longer than its five seconds to answer in.)
  defp reload, do: :ok = GenServer.call(Store, :reload, 300_000)

  @tag timeout: 300_000
  test "every creature of world 51 as the zone spawns it, and every creature with its own values" do
    {_count, cs} = Creatures.load_spawns(Creatures.new(51))
    spawned = for {_guid, c} <- cs.creatures, do: {c.entity.creature_id, c.entity.level || 1}
    own = for %{id: id} <- Store.list(:creature_overrides), level <- [1, 20, 50], do: {id, level}
    # Levels with no CreatureLevel row, and a creature the data does not have.
    odd = [{2, 0}, {2, 500}, {999_999_999, 10}]

    pairs = Enum.uniq(spawned ++ own ++ odd)
    assert length(pairs) > 5_000

    # Asked twice: the second answer is the kept one.
    for _ <- 1..2, {id, level} <- pairs do
      assert CreatureProperties.properties(id, level) === CreatureProperties.compute(id, level),
             "creature #{id} at level #{level}"
    end
  end

  # Shield, armor, interrupt armor with its recharge, experience, the shield's rules.
  @own [41, 42, 44, 45, 46, 131, 175, 176, 177, 178]
  @ultimate_symbiote 56_185

  @tag timeout: 300_000
  test "a creature with values of its own and one of the same rows without any never share a kept map" do
    own = for %{id: id, properties: list} <- Store.list(:creature_overrides), Enum.any?(list, &(hd(&1) in @own)), do: id
    with_row = MapSet.new(Store.list(:creature_overrides), & &1.id)
    rows = &{&1[:archetype_id], &1[:difficulty_id], &1[:tier_id]}
    plain = for c <- Store.list(:creatures), c.id not in with_row, into: %{}, do: {rows.(c), c.id}

    pairs =
      for id <- own, {:ok, c} <- [Store.get(:creatures, id)], twin = plain[rows.(c)], do: {id, twin}

    assert length(pairs) > 500
    # It keeps its rows' armor; no other creature has its rows.
    pairs = [{@ultimate_symbiote, @ultimate_symbiote} | pairs]

    # Whichever of the two is asked for first.
    for order <- [& &1, &Enum.reverse/1] do
      Derived.loading()
      Derived.loaded()

      for {id, twin} <- pairs, asked <- order.([id, twin]) do
        kept = CreatureProperties.properties(asked, 50)
        for p <- @own, do: assert(kept[p] === CreatureProperties.property(asked, 50, p), "creature #{asked}, property #{p}")
      end
    end
  end

  test "a data load drops the kept properties" do
    [%{id: id} = row | _] = Store.list(:creature_overrides)
    before = CreatureProperties.properties(id, 30)
    changed = %{row | properties: [[@base_health, 123_456.0]]}

    try do
      :ets.insert(:bezgelor_data_creature_overrides, {id, changed})
      assert CreatureProperties.properties(id, 30) == before

      Derived.loading()
      Derived.loaded()

      assert CreatureProperties.properties(id, 30) == CreatureProperties.compute(id, 30)
      refute CreatureProperties.properties(id, 30) == before
    after
      reload()
    end

    assert CreatureProperties.properties(id, 30) == before
  end

  @tag timeout: 300_000
  test "Store.reload/0 empties the table" do
    CreatureProperties.properties(2, 10)
    assert Derived.info().entries > 0
    reload()
    assert Derived.info().entries == 0
  end

  test "a value worked out while the data is loading, or by other code, is not served again" do
    key = {__MODULE__, make_ref()}

    Derived.loading()
    assert Derived.memo(key, 1, fn -> :half_loaded end) == :half_loaded
    Derived.loaded()
    assert Derived.memo(key, 1, fn -> :loaded end) == :loaded
    assert Derived.memo(key, 1, fn -> :again end) == :loaded
    assert Derived.memo(key, 2, fn -> :new_code end) == :new_code

    # A load that starts and ends while the value is worked out.
    late = {__MODULE__, make_ref()}

    Derived.memo(late, 1, fn ->
      Derived.loading()
      Derived.loaded()
      :old_data
    end)

    assert Derived.memo(late, 1, fn -> :new_data end) == :new_data
  end
end

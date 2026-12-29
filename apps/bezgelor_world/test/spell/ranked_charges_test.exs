defmodule BezgelorWorld.Spell.RankedChargesTest do
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Spell.{Caster, Charges}

  @blade 28756

  defp esper do
    %{
      guid: 0x2000_0001,
      type: :player,
      entity_type: 20,
      class: 3,
      level: 50,
      faction: 167,
      position: {100.0, 0.0, 100.0},
      rotation: {0.0, 0.0, 0.0},
      health: 100,
      max_health: 100,
      alive?: true,
      vitals: %{}
    }
  end

  defp cast(caster, tier, now) do
    cast_and_execute(caster, %{spell4_base_id: @blade, tier: tier}, esper(), now)
  end

  defp cast_and_execute(caster, request, unit, now) do
    {caster, actions} = Caster.cast(caster, request, unit, now)

    case Enum.find(actions, &match?({:schedule, _, _}, &1)) do
      {:schedule, delay, cast_id} ->
        {caster, execution} = Caster.execute(caster, cast_id, unit, now + delay, %{})
        {caster, actions ++ execution}

      nil ->
        {caster, actions}
    end
  end

  defp left(caster, tier) do
    {:ok, spell4} = Store.get_spell4_for_tier(@blade, tier)
    Caster.charges_left(caster, spell4)
  end

  defp charge_packet(actions) do
    assert {:to_caster, :server_spell_ability_charges, data} =
             List.keyfind(actions, :server_spell_ability_charges, 1)

    {:ok, base, reader} = PacketReader.read_bits(PacketReader.new(data), 18)
    {:ok, count, _} = PacketReader.read_uint32(reader)
    {base, count}
  end

  test "switching rank preserves charges spent, even when the cap changes" do
    {caster, actions} = cast(Caster.new(), 9, 0)
    assert charge_packet(actions) == {@blade, 2}
    assert left(caster, 5) == 1

    {caster, actions} = cast(caster, 5, 1_000)
    assert charge_packet(actions) == {@blade, 0}
    assert left(caster, 9) == 1

    {caster, actions} = cast(caster, 1, 2_000)
    assert [{:to_caster, :server_spell_cast_result, data}] = actions
    {:ok, _, reader} = PacketReader.read_uint32(PacketReader.new(data))
    {:ok, 44641, reader} = PacketReader.read_bits(reader, 18)
    assert {:ok, 0xB6, _} = PacketReader.read_bits(reader, 9)
    assert left(caster, 9) == 1
  end

  test "a rank change and two moves keep the first reduced recharge deadline" do
    unit = Map.put(esper(), :properties, %{136 => 0.85})
    request = %{spell4_base_id: @blade, tier: 9}
    {caster, started} = cast_and_execute(Caster.new(), request, unit, 0)
    assert charge_packet(started) == {@blade, 2}

    # A second spend at the lower rank uses the same pool, now empty.
    {caster, actions} = cast(caster, 5, 1_000)
    assert charge_packet(actions) == {@blade, 0}
    refute List.keymember?(actions, :schedule_recharge, 0)

    # Concentrated Blade takes 12 seconds, reduced to 10.2 at the first press.
    tiers = %{@blade => 5}
    {first, timers} = Caster.resume_charges(Caster.new(), caster.charges, tiers, 3_000)
    assert [{:schedule_recharge, 7_200, @blade, first_ref}] = timers
    assert left(first, 5) == 0

    {second, timers} = Caster.resume_charges(Caster.new(), first.charges, tiers, 10_199)
    assert [{:schedule_recharge, 1, @blade, second_ref}] = timers
    refute first_ref == second_ref
    assert left(second, 5) == 0

    {ready, actions} = Caster.recharge(second, @blade, 10_200, tiers)
    assert charge_packet(actions) == {@blade, 2}
    assert left(ready, 5) == 2
    assert {^ready, []} = Caster.recharge(ready, @blade, 12_000, tiers)
  end

  test "the rune-set grant uses the held rank's pool and publishes its new count" do
    {caster, actions} = cast(Caster.new(), 9, 0)

    assert {:schedule_recharge, 12_000, @blade, recharge_ref} =
             List.keyfind(actions, :schedule_recharge, 0)

    assert is_reference(recharge_ref)
    {caster, actions} = cast(caster, 9, 1_000)
    refute List.keyfind(actions, :schedule_recharge, 0)
    assert left(caster, 9) == 1

    # The Mind Burst rune-set trigger's child applies ModifyAbilityCharges row 228968.
    unit = Map.put(esper(), :ability_tiers, %{@blade => 9})

    {caster, actions} =
      cast_and_execute(caster, %{spell4_id: 87353, user_initiated: false}, unit, 2_000)

    assert charge_packet(actions) == {@blade, 2}
    assert left(caster, 9) == 2
    refute List.keyfind(actions, :schedule_recharge, 0)
    assert %{due_at: 12_000, recharge_ref: ^recharge_ref} = caster.charges[@blade]

    assert {^caster, []} = Caster.recharge(caster, @blade, 11_999, %{@blade => 9})
    {caster, actions} = Caster.recharge(caster, @blade, 12_000, %{@blade => 9})
    assert charge_packet(actions) == {@blade, 3}
    assert left(caster, 9) == 3
  end

  test "recharge restores the row's two or three charges, including after a rank change" do
    for {tier, cap} <- [{5, 2}, {9, 3}] do
      # Start the timer at the previous rank. The next tick uses the rank now held.
      {caster, _} = cast(Caster.new(), 1, 0)

      caster =
        Enum.reduce(1..(cap - 1), caster, fn i, caster ->
          {caster, actions} = cast(caster, tier, i * 1_000)
          refute List.keyfind(actions, :schedule_recharge, 0)
          caster
        end)

      assert left(caster, tier) == 0

      {caster, actions} = Caster.recharge(caster, @blade, 12_000, %{@blade => tier})
      assert charge_packet(actions) == {@blade, cap}
      assert left(caster, tier) == cap
      refute List.keyfind(actions, :schedule_recharge, 0)
    end
  end

  test "a legacy spell export without recharge count restores one charge per tick" do
    {:ok, spell4} = Store.get_spell4_for_tier(@blade, 9)
    legacy = Map.delete(spell4, :ability_recharge_count)
    {charges, _} = Charges.use(%{}, legacy, 0)
    {charges, _} = Charges.use(charges, legacy, 1_000)
    {charges, actions} = Charges.recharge(charges, legacy, 12_000, true)

    assert charge_packet(actions) == {@blade, 2}
    assert %{spent: 1, due_at: 24_000} = charges[@blade]
    assert {:schedule_recharge, 12_000, @blade, _} = List.keyfind(actions, :schedule_recharge, 0)
  end

  test "Onslaught's full Tremor refill does not let an old timer recharge the next spend" do
    tremor = 21806
    tiers = %{tremor => 5}
    warrior = %{esper() | class: 1, vitals: %{6 => 100}} |> Map.put(:ability_tiers, tiers)
    request = %{spell4_base_id: tremor, tier: 5}

    {caster, actions} = cast_and_execute(Caster.new(), request, warrior, 0)
    assert charge_packet(actions) == {tremor, 1}

    assert {:schedule_recharge, 7_500, ^tremor, old_ref} =
             List.keyfind(actions, :schedule_recharge, 0)

    # Onslaught's effect 192556 grants one charge, refilling the rank-5 pool.
    {caster, actions} = cast_and_execute(caster, %{spell4_id: 46_867}, warrior, 1_500)
    assert charge_packet(actions) == {tremor, 2}

    {caster, actions} = cast_and_execute(caster, request, warrior, 2_000)
    assert charge_packet(actions) == {tremor, 1}

    assert {:schedule_recharge, 7_500, ^tremor, new_ref} =
             List.keyfind(actions, :schedule_recharge, 0)

    assert is_reference(new_ref) and new_ref != old_ref

    {empty, actions} = cast_and_execute(caster, request, warrior, 3_500)
    assert charge_packet(actions) == {tremor, 0}
    refute List.keyfind(actions, :schedule_recharge, 0)

    assert {^empty, []} = Caster.recharge(empty, tremor, 7_500, tiers)

    {caster, actions} = Caster.recharge(empty, tremor, 9_500, tiers)
    assert charge_packet(actions) == {tremor, 1}

    assert {:schedule_recharge, 7_500, ^tremor, next_ref} =
             List.keyfind(actions, :schedule_recharge, 0)

    assert is_reference(next_ref) and next_ref != new_ref

    {_caster, actions} = Caster.recharge(caster, tremor, 17_000, tiers)
    assert charge_packet(actions) == {tremor, 2}
    refute List.keyfind(actions, :schedule_recharge, 0)
  end

  test "an uncharged rank does not receive a packet for a charged rank's recharge" do
    tremor = 21806
    warrior = %{esper() | class: 1, vitals: %{6 => 100}}
    {caster, actions} = Caster.cast(Caster.new(), %{spell4_base_id: tremor, tier: 5}, warrior, 0)
    assert charge_packet(actions) == {tremor, 1}
    {:ok, charged} = Store.get_spell4_for_tier(tremor, 5)

    assert {caster, []} = Caster.recharge(caster, tremor, 7_500, %{tremor => 1})
    assert Caster.charges_left(caster, charged) == 2
  end

  test "a recharge due during a transfer is applied before the destination announces counts" do
    {caster, _} = cast(Caster.new(), 1, -20_000)
    {caster, _} = cast(caster, 1, -19_000)

    {arriving, actions} = Caster.resume_charges(Caster.new(), caster.charges, %{}, -5_000)
    assert left(arriving, 1) == 1
    assert [{:schedule_recharge, 9_000, @blade, recharge_ref}] = actions
    assert is_reference(recharge_ref)

    {arriving, actions} = Caster.resume_charges(Caster.new(), caster.charges, %{}, 5_000)
    assert left(arriving, 1) == 2
    assert actions == []
  end
end

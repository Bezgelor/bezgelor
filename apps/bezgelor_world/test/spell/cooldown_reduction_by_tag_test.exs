defmodule BezgelorWorld.Spell.CooldownReductionByTagTest do
  @moduledoc """
  CooldownReductionModifier (UnitProperty2 136) shortens the cooldown only of spells tagged 1, 2 or 7
  (Assault, Support, Utility; Spell4 spell4TagId00-04), as the client's cooldown start
  (0x14046b1e0) and `Spell:GetCooldownTime` (0x1405ea630) both call 0x1404823c0 first.
  Spell4Aura's sharedCooldownUsesReduction carries the answer: false is known untagged,
  true is tagged, and an omitted flag is an older export. Charge recharges ask for no tag.
  """
  use ExUnit.Case, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Spell.{Caster, PlayerProperties}

  @property 136
  @aura_table :bezgelor_data_spell4_auras

  # Warrior - Breaching Strikes, tag 1 (Assault), 10 s cooldown, no shared group.
  @breaching_strikes 32_353
  # Stalker - Punish, tag 1 (Assault), two charges, 15 s recharge.
  @punish_base 32_336
  @punish 48_584
  # Gadget - Vanish (item Aileron's Veil), untagged, 60 s cooldown.
  @vanish 52_608

  defp player(class, properties) do
    %{
      guid: 0x2000_0001,
      type: :player,
      entity_type: 20,
      position: {100.0, 0.0, 100.0},
      rotation: {1.5, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 50,
      health: 1_000,
      max_health: 1_000,
      properties: Map.merge(PlayerProperties.base(class, 50), properties),
      alive?: true,
      class: class,
      # Every class resource, so no ability is refused for its cost.
      vitals: Map.new(1..20, &{&1, 1_000.0}),
      abilities: [],
      action_set: [],
      # Breaching Strikes' readiness window (fluff aura 54378).
      auras: [if(class == 1, do: 54_378, else: nil)] |> Enum.reject(&is_nil/1)
    }
  end

  defp with_aura_row(spell4_id, row) do
    original = :ets.take(@aura_table, spell4_id)
    :ets.insert(@aura_table, {spell4_id, row})

    ExUnit.Callbacks.on_exit(fn ->
      :ets.delete(@aura_table, spell4_id)
      if original != [], do: :ets.insert(@aura_table, original)
    end)
  end

  defp finish_cast({caster, actions}, unit, now) do
    case Enum.find(actions, &match?({:schedule, _, _}, &1)) do
      {:schedule, delay, id} -> Caster.execute(caster, id, unit, now + delay)
      nil -> {caster, actions}
    end
  end

  defp personal_cooldown(spell4_id, tag_flag) do
    row =
      case tag_flag do
        :missing -> %{}
        flag -> %{sharedCooldownUsesReduction: flag}
      end

    with_aura_row(spell4_id, row)
    unit = player(1, %{@property => 0.8})
    request = %{spell4_id: spell4_id, user_initiated: true}
    {caster, actions} = Caster.cast(Caster.new(), request, unit, 0)
    {caster, actions} = finish_cast({caster, actions}, unit, 0)

    {caster, actions}
  end

  defp packet_ms(actions) do
    for {:to_caster, :server_spell_cooldown_start, bin} <- actions do
      r = PacketReader.new(bin)
      {:ok, 1, r} = PacketReader.read_bits(r, 3)
      {:ok, _spell4_id, r} = PacketReader.read_bits(r, 18)
      {:ok, _type_id, r} = PacketReader.read_uint32(r)
      {:ok, remaining, _} = PacketReader.read_uint32(r)
      remaining
    end
  end

  defp recharge_delay(tag_flag) do
    row =
      case tag_flag do
        :missing -> %{}
        flag -> %{sharedCooldownUsesReduction: flag}
      end

    with_aura_row(@punish, row)
    unit = player(5, %{@property => 0.8})
    {_caster, actions} = Caster.cast(Caster.new(), %{spell4_base_id: @punish_base, tier: 1}, unit, 0)
    assert {:schedule_recharge, delay, @punish_base, _ref} =
             List.keyfind(actions, :schedule_recharge, 0)

    delay
  end

  test "an Assault-tagged spell's 10 s cooldown starts 8 s at 0.8 and the packet says 8000" do
    {caster, actions} = personal_cooldown(@breaching_strikes, true)
    assert caster.cooldowns[@breaching_strikes] == 8_000
    assert packet_ms(actions) == [8_000]
  end

  test "the same spell flagged untagged starts its table's 10 s and the packet says 10000" do
    {caster, actions} = personal_cooldown(@breaching_strikes, false)
    assert caster.cooldowns[@breaching_strikes] == 10_000
    assert packet_ms(actions) == [10_000]
  end

  test "the same spell with the flag missing keeps 8 s, as an older export does" do
    {caster, actions} = personal_cooldown(@breaching_strikes, :missing)
    assert caster.cooldowns[@breaching_strikes] == 8_000
    assert packet_ms(actions) == [8_000]
  end

  test "a factor of 1.0 leaves the cooldown unchanged whether flagged or not" do
    original = :ets.take(@aura_table, @breaching_strikes)

    on_exit(fn ->
      :ets.delete(@aura_table, @breaching_strikes)
      if original != [], do: :ets.insert(@aura_table, original)
    end)

    for flag <- [true, false, :missing] do
      row =
        case flag do
          :missing -> %{}
          f -> %{sharedCooldownUsesReduction: f}
        end

      :ets.insert(@aura_table, {@breaching_strikes, row})
      unit = player(1, %{@property => 1.0})

      {caster, _actions} =
        Caster.cast(Caster.new(), %{spell4_id: @breaching_strikes}, unit, 0)
        |> finish_cast(unit, 0)

      assert caster.cooldowns[@breaching_strikes] == 10_000
    end
  end

  test "a charge's recharge is shortened whatever the tags say, as the client's recharge bar" do
    assert recharge_delay(true) == 12_000
    assert recharge_delay(:missing) == 12_000
    assert recharge_delay(false) == 12_000
  end

  test "the recharge after that one is shortened too, whatever the tags say" do
    with_aura_row(@punish, %{sharedCooldownUsesReduction: false})
    unit = player(5, %{@property => 0.8})
    request = %{spell4_base_id: @punish_base, tier: 1}
    {caster, _} = Caster.cast(Caster.new(), request, unit, 0)
    {caster, _} = Caster.cast(caster, request, unit, 2_000)
    assert %{spent: 2, due_at: 12_000} = caster.charges[@punish_base]

    {caster, actions} = Caster.recharge(caster, @punish_base, 12_000, %{@punish_base => 1}, unit)
    assert %{spent: 1, due_at: 24_000} = caster.charges[@punish_base]

    assert {:schedule_recharge, 12_000, @punish_base, _ref} =
             List.keyfind(actions, :schedule_recharge, 0)
  end

  test "the untagged gadget Vanish keeps its 60 s cooldown at 0.8" do
    {caster, actions} = personal_cooldown(@vanish, false)
    assert caster.cooldowns[@vanish] == 60_000
    assert packet_ms(actions) == [60_000]
  end
end

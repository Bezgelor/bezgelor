defmodule BezgelorWorld.Spell.FoodBuffTest do
  @moduledoc """
  Food and drink (Spell.FoodBuffs): eating is a channel that restores health and focus each
  pulse; the buff the food's tooltip promises after eating is linked by no client table and is
  cast on the eater when the channel's last pulse executes. Item 18489 casts Spell4 82357
  (ItemSpecial 4941): a 6 s channel pulsing every second after 1 s, each pulse proxying 82351;
  its tooltip names Spell4 34816 (two 30 minute UnitPropertyModifier rows) as the buff.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, FoodBuffs, PlayerProperties}

  @food_spell 82357
  @pulse_spell 82351
  @buff_spell 34816

  defp player do
    %{
      guid: 0x2000_0001,
      type: :player,
      entity_type: 20,
      position: {100.0, 0.0, 100.0},
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 10,
      health: 300,
      max_health: 600,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(1, 10),
      alive?: true,
      class: 1,
      vitals: %{},
      abilities: [],
      action_set: [],
      auras: []
    }
  end

  defp world do
    counter = :counters.new(1, [])

    %{
      units_near: fn _position, _radius -> [] end,
      unit: fn _guid -> nil end,
      random: fn
        95, 103 -> 100
        1, 10_000 -> 9_999
        0, _total -> 0
      end,
      effect_id: fn ->
        :counters.add(counter, 1, 1)
        :counters.get(counter, 1)
      end
    }
  end

  # Cast, then run the scheduled executions in time order up to `until` ms, as the zone does.
  defp run(request, until) do
    unit = player()
    {caster, actions} = Caster.cast(Caster.new(), request, unit, 0)
    drain(caster, unit, Enum.map(actions, &{0, &1}), [], until)
  end

  defp drain(caster, _unit, [], done, _until), do: {caster, Enum.reverse(done)}

  defp drain(caster, unit, [{t, {:schedule, delay, id} = action} | rest], done, until)
       when t + delay <= until do
    {caster, more} = Caster.execute(caster, id, unit, t + delay, world())
    queue = Enum.sort_by(rest ++ Enum.map(more, &{t + delay, &1}), &elem(&1, 0))
    drain(caster, unit, queue, [{t, action} | done], until)
  end

  defp drain(caster, unit, [{t, action} | rest], done, until),
    do: drain(caster, unit, rest, [{t, action} | done], until)

  defp started(timed), do: for({_t, {:to_all, :server_spell_start, _}} <- timed, do: :start)

  defp auras(timed, spell4),
    do: for({t, {:apply_aura, _guid, %{spell4_id: ^spell4}}} <- timed, do: t)

  test "the link is derived for the food's spell" do
    assert FoodBuffs.buff(@food_spell) == @buff_spell
    assert FoodBuffs.buff(@pulse_spell) == nil
  end

  test "a whole meal gives the buff once, on the eater, when the channel's last pulse executes" do
    {_caster, timed} = run(%{spell4_id: @food_spell, tier: 1}, 60_000)

    assert length(started(timed)) >= 1
    assert [t] = timed |> auras(@buff_spell) |> Enum.uniq()
    assert t == 6_000

    assert for(
             {_t, {:apply_aura, guid, %{spell4_id: @buff_spell}}} <- timed,
             uniq: true,
             do: guid
           ) == [player().guid]
  end

  # A vendor's drink: its tooltip promises "Movement Speed will increase by 5% for 30 minutes", and only the names of
  # the two spells pair them. Item 31810 casts 53917; 53916 adds 0.05 to the movement speed.
  test "a vendor's drink gives its buff the same way" do
    assert Store.get_item_special(31_810).spell4IdOnActivate == 53_917

    {_caster, timed} = run(%{spell4_id: 53_917, tier: 1}, 60_000)

    assert [{6_000, aura}] =
             for(
               {t, {:apply_aura, _guid, %{spell4_id: 53_916} = aura}} <- timed,
               uniq: true,
               do: {t, aura}
             )

    assert %{property: 100, flat: flat} = aura.modifier
    assert_in_delta flat, 0.05, 0.0001
  end

  test "a drink whose tooltip promises nothing gives no buff" do
    # Greko's Black Label promises no buff in its tooltip.
    assert FoodBuffs.buff(59_856) == nil
  end

  test "a meal stopped before its last pulse gives no buff" do
    {caster, timed} = run(%{spell4_id: @food_spell, tier: 1}, 3_500)
    assert auras(timed, @buff_spell) == []
    assert Caster.casting?(caster)
  end
end

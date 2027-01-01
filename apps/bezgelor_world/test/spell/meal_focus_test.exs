defmodule BezgelorWorld.Spell.MealFocusTest do
  @moduledoc """
  A meal restores Focus (#4583). Each pulse of Smoked Cubacon (Item2 18489, Spell4 82357) and of the plain food of
  vendors (82373) casts Spell4 82351, "Restores ... Health and $(eff=216690.input0pct) Focus": the amount of the Focus row
  is a parameter (type 18, the level budget, times 4), and the server read only dataBits01, which is 0.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.{Caster, PlayerProperties}

  @cubacon 82_357
  @plain_food 82_373
  @focus 15

  defp player(level) do
    %{
      guid: 0x2000_0001,
      type: :player,
      entity_type: 20,
      position: {100.0, 0.0, 100.0},
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: level,
      health: 300,
      max_health: 600,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(1, level),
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

  # The Focus each pulse of the whole meal gives the eater, the scheduled executions run in time order, as the zone does.
  defp focus_of_a_meal(spell, level) do
    unit = player(level)
    {caster, actions} = Caster.cast(Caster.new(), %{spell4_id: spell, tier: 1}, unit, 0)
    timed = drain(caster, unit, Enum.map(actions, &{0, &1}), [])
    guid = unit.guid
    for {_t, {:modify_vital, ^guid, @focus, amount}} <- timed, do: amount
  end

  defp drain(_caster, _unit, [], done), do: Enum.reverse(done)

  defp drain(caster, unit, [{t, {:schedule, delay, id}} | rest], done) when t + delay <= 10_000 do
    {caster, more} = Caster.execute(caster, id, unit, t + delay, world())
    queue = Enum.sort_by(rest ++ Enum.map(more, &{t + delay, &1}), &elem(&1, 0))
    drain(caster, unit, queue, done)
  end

  defp drain(caster, unit, [action | rest], done), do: drain(caster, unit, rest, [action | done])

  for {name, spell} <- [{"crafted food", @cubacon}, {"plain vendor food", @plain_food}] do
    test "each pulse of #{name} gives the Focus its tooltip prints" do
      for {level, amount} <- [{10, 32}, {50, 80}] do
        pulses = focus_of_a_meal(unquote(spell), level)
        assert length(pulses) >= 5
        assert Enum.uniq(pulses) == [amount], "level #{level}: #{inspect(pulses)}"
      end
    end
  end
end

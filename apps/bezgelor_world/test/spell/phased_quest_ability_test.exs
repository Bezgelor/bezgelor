defmodule BezgelorWorld.Spell.PhasedQuestAbilityTest do
  @moduledoc """
  A quest ability of several phases (`BezgelorWorld.Quest.ZoneAbilities`, castBarType 1) tells the zone of its success once,
  in its last phase. Told in each phase, one use counted as the bar began, and again for the next unit in reach.
  In a recording of "Nanite Negation" the step counts as the bar of 3 s ends (https://www.youtube.com/watch?v=cnv2cPwj3ow&t=231).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Quest.ZoneAbilities
  alias BezgelorWorld.Spell.Caster

  @player %{
    guid: 0x2000_0001,
    type: :player,
    entity_type: 20,
    position: {100.0, 0.0, 100.0},
    rotation: {0.0, 0.0, 0.0},
    hit_radius: 1.0,
    faction: 166,
    level: 50,
    health: 1_000,
    max_health: 1_000,
    shield: 0,
    max_shield: 0,
    properties: %{},
    alive?: true
  }
  @target Map.merge(@player, %{
            guid: 0x4000_0001,
            type: :creature,
            entity_type: 0,
            position: {100.0, 0.0, 97.0},
            faction: 171
          })

  # The spell, a quest it serves, and when its last phase runs (SpellPhase, ms after the press).
  for {spell4_id, quest, last} <- [
        {38_856, 7191, 1_000},
        {29_724, 5395, 3_000},
        {39_908, 6583, 2_000},
        {46_283, 6916, 2_500}
      ] do
    test "#{spell4_id} of quest #{quest} succeeds once, as its last phase runs" do
      assert ZoneAbilities.objectives_of(unquote(spell4_id)) != []
      assert [{at, [unit]}] = successes(unquote(spell4_id))
      assert unit == @target.guid
      assert_in_delta at, unquote(last), 5
    end
  end

  # Their castBarType is 0, and their first phase already has a row on the units round the player.
  for spell4_id <- [41_754, 65_242] do
    test "#{spell4_id} goes on telling each of its phases" do
      assert ZoneAbilities.objectives_of(unquote(spell4_id)) != []
      assert [{0, _}, {7_000, _}] = successes(unquote(spell4_id))
    end
  end

  # `{ms after the press, units hit}` for each success one press tells the zone.
  defp successes(spell4_id) do
    world = %{
      unit: fn id -> if id == @target.guid, do: @target end,
      units_near: fn _at, _radius -> [@target] end
    }

    request = %{
      spell4_id: spell4_id,
      target_id: @target.guid,
      client_cast_id: 1,
      objective_ability: true
    }

    {caster, actions} = Caster.cast(Caster.new(), request, @player, 0)

    for {at, {:spell_success, ^spell4_id, hit}} <- play(caster, actions, world, 0), do: {at, hit}
  end

  defp play(caster, actions, world, now) do
    Enum.map(actions, &{now, &1}) ++
      case Enum.find(actions, &match?({:schedule, _, _}, &1)) do
        {:schedule, delay, id} ->
          {caster, next} = Caster.execute(caster, id, @player, now + delay, world)
          play(caster, next, world, now + delay)

        nil ->
          []
      end
  end
end

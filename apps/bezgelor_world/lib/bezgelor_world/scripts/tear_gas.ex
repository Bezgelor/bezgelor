defmodule BezgelorWorld.Scripts.TearGas do
  @moduledoc """
  Tear Gas (Quest2 5489, Whitevale, Deadrock Prison; GitHub #1384): "Hop onto a Deadrock Patrol Copter" (QuestObjective
  8132) and "Drop Tear Gas onto Hostile Inmates from the Deadrock Patrol Copter" (13904, 30).

  The rider boards the copter (Creature2 37464, a Taxi with one passenger seat), which flies Spline2 11288 twice round
  the prison yard and back (`BezgelorWorld.VehicleRoutes`) with ActionBarShortcutSet 358 shown
  (`Zone.Mounts.vehicle_bar/1`). Its one button is Spell4 40527 "Tear Gas - Bombing Run - Whitevale - Q5489": aimed at
  the ground up to 60 m off, a 20 m circle, once in 5 s, at most 10 units, its AoE TargetGroup 4607 the very inmates the
  step counts; its only effect is a RavelSignal to retail's server script. Each living inmate the gas reaches counts
  one. The kill of an inmate counts as before. Designed (docs/design/designed-values.md, "Tear Gas: the patrol
  copter's bombing run").
  """
  use BezgelorWorld.Script, spell: 40_527

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Spell.AoeTargets

  @quest 5489
  @objective 13_904
  @accepted 1
  @copter 37_464
  @gas 40_527

  @impl true
  def on_cast(player, @gas, targets, ctx) do
    with @accepted <- Context.quest_state(ctx, player, @quest),
         @copter <- Context.riding(ctx, player),
         hit when hit > 0 <- inmates(ctx, targets) do
      [{:advance_objective, player, @objective, hit}]
    else
      _ -> :ok
    end
  end

  defp inmates(ctx, targets) do
    group = AoeTargets.aoe_creatures(@gas)

    units = targets |> Enum.uniq() |> Enum.map(&Context.creature(ctx, &1))
    Enum.count(units, &(&1 != nil and &1.alive? and &1.creature_id in group))
  end
end

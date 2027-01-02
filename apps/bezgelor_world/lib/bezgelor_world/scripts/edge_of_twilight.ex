defmodule BezgelorWorld.Scripts.EdgeOfTwilight do
  @moduledoc """
  "Edge of Twilight" (Quest2 8051 of the Exiles and 7661 of the Dominion, the crash sites outside the Grimvault; GitHub
  #3883): the wreck on an injured soldier is shot to pieces, and he goes free. Two recordings of the retail quest show it,
  one of each side ([Kirsti Ackerman, 2015](https://www.youtube.com/watch?v=fggxpqyVmQY&t=905), 15:05 to 26:25; [Mirta,
  2018](https://www.youtube.com/watch?v=d2Ug33ZNTys&t=4120), 68:40 to 70:45; docs/design/designed-values.md, Quests).
  The credit is the general rules': a Broken Fuselage is one of the units the step counts, one piece each.

    * **The soldier** lies under the wreck, and nothing can be done with him: his name is there, with no prompt. The effect
      he is created with (9475, `BezgelorData.CreatureVisualEffects`) keeps him down.
    * **The wreck** (a Destructible, `Zone.Creatures`) goes with its last hit: the client fades it out.
    * **Freed**, he is on his feet at once, says one of his five lines, runs off two seconds later, stops some ten metres
      away and is gone four seconds after the wreck. All who are there see him.

  Both wreck and soldier come back at the same moment, a minute after the wreck's end.

  Zynell Shywalk (49055) and Fraric Fruc (48384) are named by the step as well: a Hungry Cinderskin Slitherer hunts them,
  and its kill counts (`Quest.ObjectiveRules`, `@extra_credit_units`). The two themselves cannot be hurt.
  """
  use BezgelorWorld.Script, map: 1061

  alias BezgelorData.Terrain
  alias BezgelorWorld.Script.Context

  @world 1061
  # Each side's wreck, its soldier ("... - Trapped - ..." in Creature2) and what he says (LocalizedText, five in a row for
  # the Exile; the recordings have four of his and three of the Dominion's).
  @trapped %{
    49_047 => {49_053, [444_353, 444_354, 448_188, 448_189, 448_190]},
    48_362 => {48_360, [440_734, 440_735, 498_743, 498_744, 498_745]}
  }
  # Zynell Shywalk and Fraric Fruc. Their faction is Friendly To All (219), and a player could kill them all the same: a kill
  # of a unit the step names counts (`Faction.kill_target?/1`).
  @hunted [49_055, 48_384]
  @spared %{invulnerable: true, untargetable: true, passive: true, never_fights: true}

  # Every wreck of the capture lies one metre from its soldier.
  @under 3.0

  # Read from the recordings, from the wreck's last hit.
  @runs_ms 2_000
  @gone_ms 4_000
  @run 10.0
  @run_speed 8.0
  # A point of his way every so many metres, on the ground.
  @step 2.5

  @impl true
  def on_load(_ctx), do: for(hunted <- @hunted, do: {:set_flags, {:creature_id, hunted}, @spared})

  @impl true
  def on_unit_death(%{creature_id: id, position: at}, _killer, ctx)
      when is_map_key(@trapped, id) do
    {soldier, lines} = @trapped[id]
    free(under(ctx, soldier, at), at, lines)
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  @impl true
  def on_timer({:runs, soldier}, way, _ctx), do: [{:move_path, soldier, way, @run_speed}]
  def on_timer({:gone, soldier}, _data, _ctx), do: [{:leave, soldier}]
  def on_timer(_name, _data, _ctx), do: :ok

  defp free(nil, _wreck, _lines), do: []

  defp free(%{guid: soldier, position: from}, wreck, lines) do
    [
      {:creation_effects_end, soldier},
      {:say, soldier, {:line, Enum.random(lines)}},
      {:timer, {:runs, soldier}, @runs_ms, way(from, wreck)},
      {:timer, {:gone, soldier}, @gone_ms, nil}
    ]
  end

  # The soldier who lies under the wreck at `at`.
  defp under(ctx, soldier, at) do
    ctx
    |> Context.creatures(soldier)
    |> Enum.filter(&(Context.distance(&1.position, at) <= @under))
    |> Enum.min_by(&Context.distance(&1.position, at), fn -> nil end)
  end

  # Straight away from where the wreck lay, along the ground.
  defp way({x, y, z}, {wx, _wy, wz}) do
    far = max(:math.sqrt((x - wx) ** 2 + (z - wz) ** 2), 0.1)
    {dx, dz} = {(x - wx) / far, (z - wz) / far}

    for i <- 1..round(@run / @step) do
      {px, pz} = {x + dx * @step * i, z + dz * @step * i}
      {px, Terrain.height_at(@world, px, pz) || y, pz}
    end
  end
end

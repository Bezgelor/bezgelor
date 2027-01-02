defmodule BezgelorWorld.Scripts.AutomatedRepairs do
  @moduledoc """
  "Automated Repairs" (5860, Dominion, Levian Bay): an Eldan Control Panel of Security Hub Sigma frees the Repair Construct
  (Creature2 26166) in the tube beside it. GitHub #5074: the field stayed up and nothing came out.

  The force fields (26171) need no script. They are units on the tubes' props (`designed_scenery.json`), and the client
  takes each down by itself for the player whose quest has its bit, the bit of its panel.

  From the client's tables: one Spline2 row starts in the middle of each of the four tubes and leads out through the
  hub and up; no other table names them. The construct's pace is its model's run, 10 m/s, times its own MoveSpeedMultiplier
  of 0.4 (Creature2OverrideProperties).

  Designed (docs/design/designed-values.md, "The tubes of Automated Repairs"): that it comes as the panel's step is done, for
  that player alone, flies the whole way, and is gone at its end.
  """
  use BezgelorWorld.Script, quest: 5860

  alias BezgelorData.Store
  alias BezgelorWorld.Scripts.QuestHoldouts

  @quest 5860
  @construct 26_166
  # The panel's step (its index in the quest) => the spline out of its tube.
  @ways %{0 => 9621, 1 => 16_030, 2 => 9622, 3 => 16_031}
  @speed 4.0
  @free %{passive: true, never_fights: true, invulnerable: true}

  @doc "The spline out of each tube, by the index of its panel's step."
  def ways, do: @ways

  @doc "The construct's pace (m/s)."
  def speed, do: @speed

  @impl true
  def on_objective_update(%{guid: player}, @quest, index, progress, _ctx)
      when is_map_key(@ways, index) and progress > 0 do
    spline = @ways[index]

    # (the first and the last node of a spline are control points: the way starts at the second)
    case Store.get_spline(spline) do
      {:ok, %{nodes: [_, from, next | _]}} ->
        tag = {:construct, player, index}

        [
          {:despawn, {:spawned, tag}},
          {:spawn, @construct, at(from),
           %{tag: tag, only_for: player, keep_height: true, yaw: yaw(at(from), at(next))}},
          {:set_flags, {:spawned, tag}, @free},
          {:follow_spline, {:spawned, tag}, spline, @speed},
          {:timer, tag, QuestHoldouts.spline_ms(spline, @speed)}
        ]

      _ ->
        :ok
    end
  end

  def on_objective_update(_player, _quest, _index, _progress, _ctx), do: :ok

  @impl true
  def on_timer({:construct, _player, _index} = tag, _data, _ctx),
    do: [{:despawn, {:spawned, tag}}]

  def on_timer(_name, _data, _ctx), do: :ok

  defp at(node), do: {node.position0 / 1, node.position1 / 1, node.position2 / 1}

  # (the client's yaw: a unit looks along -Z at 0)
  defp yaw({x, _, z}, {tx, _, tz}), do: :math.atan2(x - tx, z - tz)
end

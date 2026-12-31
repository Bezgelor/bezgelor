defmodule BezgelorWorld.Scripts.CalmingTheStorm do
  @moduledoc """
  "Calming the Storm" (Quest2 7771, Wilderrun, both factions; GitHub #1399): "Rescue cycloned Freebot Miners"
  (QuestObjective 18073, three). A Freebot Miner (59261) spins in a cyclone, the two effects he is created with
  (`BezgelorData.CreatureVisualEffects`), and a player with the step open frees him by coming near, as a recording of the
  retail quest shows ([Kirsti, Let's Play WildStar, Part 103, 2015](https://www.youtube.com/watch?v=8EfoXXA_Xxg&t=58), three
  times between 0:58 and 1:34; docs/design/designed-values.md, Quests):

    * the cyclone ends and throws him out, the step counts;
    * he comes down a second later, 5 to 8 m off, and thanks the player;
    * he stands there, runs off 6.9 s after his release, past the place he was held, and is gone 2 s later;
    * his place is taken again some time after (`creature_respawns.json`).

  He stays in his cyclone before a player whose step is done. The client offers nothing on him (Friendly To All, no
  activate spell or prompt) and the general rules counted his kill. The step is this script's (`objectives:`), so a kill
  counts nothing and he is no kill target (`BezgelorWorld.Faction.kill_target?/1`).

  The throw is the client's own row for it, the ForcedMove of "Q7771 - Restabilization - Rand Knock Back" (Spell4 69663,
  aimed at its caster), which the zone does not carry out for a creature (kind 5): 5 to 8 m, an arc of 5 m, 1 s.
  Designed: the reach, where he runs, that a player who comes up to him before he runs off counts too (he is gone from
  everybody then), and that a player who already stands there when the quest is taken or the miner comes back frees him.
  """
  use BezgelorWorld.Script, creature: 59_261, range: 5.0, objectives: [18_073]

  require Logger

  alias BezgelorData.Terrain
  alias BezgelorWorld.Script.Context

  @quest 7771
  @accepted 1
  @step 18_073
  @index 1
  @count 3

  # How often whoever stands within his reach is looked at again.
  @look_ms 500

  @throw_m {5.0, 8.0}
  @throw_height 5.0
  @throw_ms 1_000
  @samples 8

  # "Thanks Stranger!" and "Restabilization complete, thanks friend!", both heard in the recording, and "Rebooting
  # gyroscopic stabilizers... There. Much better!", which stands beside them in the client's texts.
  @thanks [{:text_id, 565_378}, {:text_id, 565_512}, {:text_id, 565_505}]
  @thanks_ms 1_000

  @runs_ms 6_850
  @gone_ms 8_800
  @run_speed 8.0
  @run_m 16.0
  @stride 2.0

  # The steepest ground he is thrown onto, and that he runs over (metres up or down, a stride for the run).
  @drop 3.0
  @climb 1.5
  @ways 12

  def throw_m, do: @throw_m
  def throw_ms, do: @throw_ms
  def throw_height, do: @throw_height

  # State: nil in his cyclone; the players he has counted for once he is freed; `:gone` as he runs off.
  @impl true
  def on_load(_ctx), do: {[], nil}

  @impl true
  def on_enter_range(_player, ctx), do: look(ctx)

  @impl true
  def on_timer(:look, _data, ctx), do: look(ctx)
  def on_timer(:thanks, _data, _ctx), do: [{:say, :self, @thanks}]
  def on_timer(:runs, way, _ctx), do: {[{:move_path, :self, way, @run_speed}], :gone}
  def on_timer(:gone, _data, _ctx), do: {[{:leave, :self}], nil}

  # Whoever stays within his reach is looked at again, not only as they come: the quest can be taken beside him, and a
  # player can wait where he comes back. (One timer of the name: an arrival starts it anew.)
  defp look(ctx) do
    near = for %{guid: guid} <- Context.players(ctx), Context.in_range?(ctx, guid), do: guid
    again = if near == [], do: [], else: [{:timer, :look, @look_ms}]
    {actions, state} = near |> Enum.filter(&open?(ctx, &1)) |> come(Context.state(ctx), ctx)
    {again ++ actions, state}
  end

  defp come([], state, _ctx), do: {[], state}
  defp come(_players, :gone, _ctx), do: {[], :gone}

  defp come(players, nil, ctx) do
    case Context.owner(ctx) do
      %{alive?: true} = miner ->
        Logger.debug(
          "[CalmingTheStorm] #{inspect(players)} freed the miner #{miner.guid} at #{inspect(miner.position)}"
        )

        {Enum.map(players, &count/1) ++ freed(ctx, miner), players}

      _gone ->
        {[], nil}
    end
  end

  defp come(players, counted, _ctx) do
    more = players -- counted
    {Enum.map(more, &count/1), more ++ counted}
  end

  defp open?(ctx, player) do
    Context.quest_state(ctx, player, @quest) == @accepted and
      Enum.at(Context.quest_objectives(ctx, player, @quest) || [], @index, 0) < @count
  end

  defp count(player), do: {:advance_objective, player, @step, 1}

  defp freed(ctx, %{position: from, rotation: rotation}) do
    %{landing: landing, way: way} = way_out(ctx.world_id, from)
    {yaw, _, _} = rotation || {0.0, 0.0, 0.0}

    [
      {:creation_effects_end, :self},
      {:pose, :self, arc(from, landing, yaw), :still},
      {:timer, :thanks, @thanks_ms},
      {:timer, :runs, @runs_ms, way},
      {:timer, :gone, @gone_ms}
    ]
  end

  # The flight, in which he keeps his facing.
  defp arc({x, y, z}, {tx, ty, tz}, yaw) do
    for n <- 0..@samples do
      t = n / @samples

      at =
        {x + (tx - x) * t, y + (ty - y) * t + 4 * @throw_height * t * (1 - t), z + (tz - z) * t}

      {round(t * @throw_ms), at, ahead(at, yaw)}
    end
  end

  defp ahead({x, y, z}, yaw), do: {x - 10 * :math.sin(yaw), y, z - 10 * :math.cos(yaw)}

  @doc """
  Where a miner held at `from` lands and the points he runs through: any way whose ground lets him land and run back past
  his place, the first of #{@ways} from a random one; with none he comes down on his own place.
  """
  @spec way_out(non_neg_integer(), {float(), float(), float()}) :: %{
          landing: {float(), float(), float()},
          way: [{float(), float(), float()}]
        }
  def way_out(world_id, {_, y, _} = from) do
    {near, far} = @throw_m
    metres = near + :rand.uniform() * (far - near)
    start = :rand.uniform() * 2 * :math.pi()

    ways =
      for n <- 0..(@ways - 1),
          angle = start + n * 2 * :math.pi() / @ways,
          {_, ly, _} = landing <- [ground(world_id, from, angle, metres)],
          abs(ly - y) <= @drop,
          way = run(world_id, landing, angle + :math.pi()),
          length(way) * @stride > metres,
          do: %{landing: landing, way: way}

    List.first(ways) || %{landing: from, way: [from]}
  end

  # The strides from the landing back through his place and on, as far as the ground allows.
  defp run(world_id, {_, y, _} = landing, angle) do
    1..round(@run_m / @stride)
    |> Enum.map(&ground(world_id, landing, angle, &1 * @stride))
    |> Enum.reduce_while({[], y}, fn {_, y, _} = to, {way, last} ->
      if abs(y - last) <= @climb, do: {:cont, {[to | way], y}}, else: {:halt, {way, last}}
    end)
    |> elem(0)
    |> Enum.reverse()
  end

  defp ground(world_id, {x, y, z}, angle, metres) do
    {tx, tz} = {x + metres * :math.sin(angle), z + metres * :math.cos(angle)}
    {tx, Terrain.height_at(world_id, tx, tz) || y, tz}
  end
end

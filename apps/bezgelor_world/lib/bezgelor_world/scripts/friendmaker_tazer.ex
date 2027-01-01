defmodule BezgelorWorld.Scripts.FriendmakerTazer do
  @moduledoc """
  The "Friendmaker" tazer of "Get Along Little Dawngrazer" (Quest2 7191, Malgrave; GitHub #3750): what Spell4 38856
  does to the Roughback Grazer (34773) it is cast at. Its one row on the target is a RavelSignal to retail's script.

  Two recordings of the live game show it, fourteen uses in all (https://www.youtube.com/watch?v=ZGm9nq6pU8Q&t=32 and
  https://www.youtube.com/watch?v=zj7Ykms7Klo&t=767):

    * eleven grazers turn friendly as the cast lands, gallop off to Rancher Rishka's Camp 0.3 s later and are gone 4 s
      after the use, wherever they are by then;
    * three die of it: Spell4 64892 "Q7191 Electric Gib Death with Smolder Decal - Flavor instakill" bursts them. That use
      counts as the others do, the player has the experience of the kill and no loot. The first one also does the
      quest's hidden step 17905 ("Tazed a dawngrazer to death"), on which the client rings Rishka's call 6866 by itself.

  The grazer is the world's own: it leaves for everybody and is back after the respawn time of its rank. Chosen values:
  docs/design/designed-values.md, "The Friendmaker tazer".
  """
  use BezgelorWorld.Script, spell: 38_856

  alias BezgelorData.Terrain
  alias BezgelorWorld.Script.Context

  @world 1061
  @grazer 34_773
  @instakill 64_892
  @death_step 17_905
  # The faction of the herd at the camp (35470), friendly to both sides.
  @friendly 219
  # Rancher Rishka's place in her camp.
  @camp {2240.1, -904.3, 4187.3}

  # Three deaths in fourteen recorded uses.
  @kill_chance 0.2
  @starts_ms 300
  @gone_ms 4_000
  @calms_ms 100
  # Metres a second: about 45 m to the camp's edge in 3.4 s (zj7Ykms7Klo, 12:49 to 12:52).
  @gallop 13.0
  # It stops short of Rishka and her fire.
  @short_of_camp 6.0
  # The path follows the ground from point to point.
  @stride 4.0

  @doc """
  The share of the uses on a grazer not running home from a fight that kill it; a binding's `%{kill_chance: x}` sets
  another (the tests).
  """
  @spec kill_chance(term()) :: float()
  def kill_chance(args),
    do: if(is_map(args), do: Map.get(args, :kill_chance, @kill_chance), else: @kill_chance)

  @doc "How long after the use the grazer is gone (ms)."
  def gone_ms, do: @gone_ms

  @impl true
  def on_load(_ctx), do: {[], %{}}

  @impl true
  def on_cast(player, _spell4_id, targets, ctx) do
    case Enum.find(targets, &grazer?(ctx, &1)) do
      nil ->
        :ok

      unit ->
        cond do
          # (another player's use has done with it already: this one counts too, and the scene plays once)
          is_map_key(running(ctx), unit) -> [{:use_unit, player, unit}]
          killed?(ctx, unit) -> tazed(ctx, unit, kill(player, unit))
          true -> tazed(ctx, unit, send_home(player, unit))
        end
    end
  end

  @impl true
  def on_timer({:gallop, unit}, _data, ctx) do
    case Context.creature(ctx, unit) do
      # (a fight ends with the grazer's next look round, which may not have come yet)
      %{alive?: true, in_combat?: true} -> [{:evade, unit}, {:timer, {:gallop, unit}, @calms_ms}]
      %{alive?: true, position: position} -> [{:pose, unit, way_home(position)}]
      _ -> :ok
    end
  end

  # (after a death it is gone already; it comes back as the unit it was: a respawn keeps the faction it left with)
  def on_timer({:gone, unit}, faction, ctx) do
    {[
       {:leave, unit},
       {:clear_flags, unit, [:no_loot, :never_fights]},
       {:set_faction, unit, faction}
     ], Map.delete(running(ctx), unit)}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # Whatever becomes of it, the grazer is the camp's friend from now on and its scene is over after `@gone_ms`.
  defp tazed(ctx, unit, actions) do
    %{faction: faction} = Context.creature(ctx, unit)

    {[{:set_faction, unit, @friendly} | actions] ++ [{:timer, {:gone, unit}, @gone_ms, faction}],
     Map.put(running(ctx), unit, true)}
  end

  # (friendly first, as any tazed grazer: 64892 is a spell for an ally)
  defp kill(player, unit) do
    [
      # (before the use, which may be the quest's last: a step counts only while the quest is under way)
      {:advance_objective, player, @death_step, 1},
      {:use_unit, player, unit},
      {:set_flags, unit, %{no_loot: true}},
      {:player_cast, player, @instakill, unit}
    ]
  end

  defp send_home(player, unit) do
    [
      {:use_unit, player, unit},
      # (it lets go of who it fights, no hit draws it back into a fight, and it does nothing of its own on the way)
      {:evade, unit},
      {:set_flags, unit, %{never_fights: true}},
      {:hold, unit, @gone_ms},
      {:timer, {:gallop, unit}, @starts_ms}
    ]
  end

  # Nothing hurts a grazer that runs home from a fight: that one is only sent to the camp.
  defp killed?(ctx, unit) do
    not match?(%{ai_state: :evade}, Context.creature(ctx, unit)) and
      :rand.uniform() <= kill_chance(Context.args(ctx))
  end

  @doc """
  The gallop from `from` towards the camp, as the samples of a `{:pose, ...}`: over the ground, looking ahead, as far as
  it comes until it is gone.
  """
  @spec way_home({float(), float(), float()}) :: [{non_neg_integer(), tuple(), tuple()}]
  def way_home({x, y, z} = from) do
    {cx, cy, cz} = @camp
    far = Context.distance({x, 0.0, z}, {cx, 0.0, cz})
    run_ms = @gone_ms - @starts_ms
    way = min(@gallop * run_ms / 1000, max(far - @short_of_camp, 0.0))

    at = fn metres ->
      k = if far > 0.0, do: metres / far, else: 0.0
      {px, pz} = {x + (cx - x) * k, z + (cz - z) * k}
      {px, Terrain.height_at(@world, px, pz) || y + (cy - y) * k, pz}
    end

    steps = ceil(way / @stride)

    points =
      if steps > 0,
        do: [{0.0, from} | for(i <- 1..steps, do: {way * i / steps, at.(way * i / steps)})],
        else: [{0.0, from}]

    for {metres, {_, py, _} = point} <- points do
      # (level: it leans neither up nor down the slope)
      {ax, _, az} = at.(metres + 2 * @stride)
      # (a shorter way is run more slowly: it is on its way until it is gone)
      {round(metres / max(way, 0.1) * run_ms), point, {ax, py, az}}
    end
  end

  defp grazer?(ctx, unit),
    do: match?(%{creature_id: @grazer, alive?: true}, Context.creature(ctx, unit))

  defp running(ctx), do: Context.state(ctx) || %{}
end

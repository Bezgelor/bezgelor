defmodule BezgelorWorld.Scripts.FrostMelter do
  @moduledoc """
  The Aurin Frost Melter of "Thawing Out the Wildlife" (Quest2 5061, Whitevale; GitHub #1236): what Spell4 28356 does to
  the frozen animal it is cast at. Its one row is a RavelSignal to retail's script; the animals stand in Deep Freeze
  (28262, `BezgelorData.StandingAuras`), which the melter asks of its target.

  A recording of the live game shows seven thaws (https://www.youtube.com/watch?v=t2PDOLE3u0E&t=1130). As the cast ends
  the step counts, the ice goes, a small panel says what comes (three texts, LocalizedText 175184 to 175186, that no
  StoryPanel row has; the client writes it in the chat too), and the animal

    * dies of it (three), with no experience and no loot for the player;
    * attacks (two): it turns hostile 0.7 s later and is an ordinary foe, with experience and loot;
    * runs for its life (two): it sets off after 1 s and is gone 4 s after the thaw, still in view.

  The animal is the world's own: it goes for everybody and is back in its ice after its respawn time. Chosen values:
  docs/design/designed-values.md, "The Aurin Frost Melter".
  """
  use BezgelorWorld.Script, spell: 28_356

  alias BezgelorData.Terrain
  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Script.Context

  # Warm-Weather Jabbit, Pumera, Girrok, Razortail.
  @animals [19_950, 19_968, 19_969, 19_970]
  @deep_freeze 28_262

  @outcomes [:dies, :attacks, :runs]
  @panels %{dies: 175_184, attacks: 175_185, runs: 175_186}
  @panel_ms 5_000

  @turns_ms 700
  # How often a foe whose fight may be over is looked at.
  @calm_ms 5_000

  @starts_ms 1_000
  @gone_ms 4_000
  # Metres a second.
  @run 7.0
  # The path follows the ground from point to point.
  @stride 3.0

  @doc "What a thawed animal does: one of the three, equally likely; a binding's `%{outcome: x}` names it (the tests)."
  @spec outcome(term()) :: :dies | :attacks | :runs
  def outcome(%{outcome: outcome}) when outcome in @outcomes, do: outcome
  def outcome(_args), do: Enum.random(@outcomes)

  # The state holds the thawed animals that are still about.
  @impl true
  def on_load(_ctx), do: {[], MapSet.new()}

  @impl true
  def on_cast(player, _spell4_id, targets, ctx) do
    case Enum.find(targets, &animal?(ctx, &1)) do
      nil ->
        :ok

      unit ->
        # (a cast begun before another player's thawed it counts too, and the scene plays once)
        if frozen?(ctx, unit),
          do: thaw(player, unit, outcome(Context.args(ctx)), ctx),
          else: [{:use_unit, player, unit}]
    end
  end

  defp thaw(player, unit, outcome, ctx) do
    panel = ServerStoryPanelCustomShow.new(:default, @panels[outcome], duration_ms: @panel_ms)

    {[
       {:use_unit, player, unit},
       {:remove_aura, unit, @deep_freeze, :any},
       {:packet, player, panel}
       | scene(outcome, player, unit)
     ], if(outcome == :dies, do: Context.state(ctx), else: MapSet.put(Context.state(ctx), unit))}
  end

  # (nobody is on its threat list, so nobody has the kill)
  defp scene(:dies, _player, unit), do: [{:kill, unit}]
  defp scene(:attacks, player, unit), do: [{:timer, {:turn, unit}, @turns_ms, player}]

  # (no hit draws it into a fight, and it does nothing of its own on the way)
  defp scene(:runs, player, unit) do
    [
      {:set_flags, unit, %{never_fights: true}},
      {:hold, unit, @gone_ms},
      {:timer, {:run, unit}, @starts_ms, player},
      {:timer, {:gone, unit}, @gone_ms}
    ]
  end

  @impl true
  def on_timer({:turn, unit}, player, _ctx),
    do: [{:turn_foes, unit, player}, {:timer, {:calm, unit}, @calm_ms}]

  # A foe nobody fights any more goes, or it would stand there hostile and without its ice.
  def on_timer({:calm, unit}, _data, ctx) do
    case Context.creature(ctx, unit) do
      %{alive?: true, in_combat?: true} -> [{:timer, {:calm, unit}, @calm_ms}]
      %{alive?: true} -> {[{:leave, unit}], done(ctx, unit)}
      _ -> {[], done(ctx, unit)}
    end
  end

  def on_timer({:run, unit}, player, ctx) do
    with %{alive?: true, position: from, rotation: rotation} <- Context.creature(ctx, unit) do
      threat = Context.player(ctx, player)
      [{:pose, unit, way_out(ctx.world_id, from, away(from, threat, rotation))}]
    else
      _ -> :ok
    end
  end

  def on_timer({:gone, unit}, _data, ctx),
    do: {[{:leave, unit}, {:clear_flags, unit, [:never_fights]}], done(ctx, unit)}

  def on_timer(_name, _data, _ctx), do: :ok

  # The bearing it runs on, as `{dx, dz}`: away from the player; the way it faces when they are gone or stand on it.
  defp away({x, _, z}, threat, rotation) do
    {tx, _, tz} = if threat, do: threat.position, else: {x, 0.0, z}
    far = Context.distance({x, 0.0, z}, {tx, 0.0, tz})

    if far > 0.1 do
      {(x - tx) / far, (z - tz) / far}
    else
      yaw = elem(rotation || {0.0, 0.0, 0.0}, 0)
      {-:math.sin(yaw), -:math.cos(yaw)}
    end
  end

  # The run from `from` on that bearing until it is gone, as the samples of a `{:pose, ...}`: over the ground, looking
  # ahead and level.
  defp way_out(world, {x, y, z} = from, {dx, dz}) do
    run_ms = @gone_ms - @starts_ms
    way = @run * run_ms / 1000
    steps = ceil(way / @stride)

    at = fn metres ->
      {px, pz} = {x + dx * metres, z + dz * metres}
      {px, Terrain.height_at(world, px, pz) || y, pz}
    end

    for i <- 0..steps do
      metres = way * i / steps
      {_, py, _} = point = if i == 0, do: from, else: at.(metres)
      {ax, _, az} = at.(metres + 2 * @stride)
      {round(run_ms * i / steps), point, {ax, py, az}}
    end
  end

  defp animal?(ctx, unit),
    do: match?(%{creature_id: id} when id in @animals, Context.creature(ctx, unit))

  defp frozen?(ctx, unit),
    do: Context.creature(ctx, unit).alive? and not MapSet.member?(Context.state(ctx), unit)

  defp done(ctx, unit), do: MapSet.delete(Context.state(ctx), unit)
end

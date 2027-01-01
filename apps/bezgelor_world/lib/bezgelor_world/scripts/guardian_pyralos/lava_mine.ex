defmodule BezgelorWorld.Scripts.GuardianPyralos.LavaMine do
  @moduledoc """
  A Lava Mine (Creature2 59549) of Guardian Pyralos (`BezgelorWorld.Scripts.GuardianPyralos`). From the client's tables:

    * **Mine Trigger** (69833): a circle of 1 m that looks every 250 ms who is in it (channelPulseTime), from 1 s after the
      start (channelInitialDelay) for 60 s (channelMaxTime), and signals retail's script;
    * **Mine Explode** (69824): throws back and hurts everyone within 5 m (Spell4AoeTargetConstraints 378);
    * a use, "Disarming Mine" (its activate text), takes it away.
  """
  use BezgelorWorld.Script, creature: 59_549

  alias BezgelorWorld.Script.Context

  @trigger 69_833
  @explode 69_824
  @arm_ms 1_000
  @look_ms 250
  @life_ms 60_000
  @blast_m 5.0
  # (its own DespawnUnit row takes it 2 s after the blast)
  @blast_ms 2_500

  @doc "How long a mine lies there before it goes off under somebody (ms)."
  def arm_ms, do: @arm_ms

  @impl true
  def on_load(_ctx) do
    {[
       {:auto_attack, :self, false},
       {:set_flags, :self, %{passive: true, stationary: true, never_fights: true}},
       {:timer, :arm, @arm_ms},
       {:timer, :gone, @life_ms}
     ], :armed}
  end

  @impl true
  def on_timer(:arm, _data, _ctx),
    do: [{:cast, :self, @trigger, :self, [repeat_ms: @look_ms, quiet_repeats: true]}]

  def on_timer(:explode, _data, _ctx) do
    [
      {:stop_casting, :self},
      {:cast, :self, @explode, :self, [around: @blast_m]},
      {:timer, :gone, @blast_ms}
    ]
  end

  def on_timer(:gone, _data, _ctx), do: [{:despawn, :self}]
  def on_timer(_name, _data, _ctx), do: :ok

  # Somebody is on it. (The trigger is still going off: the blast is the next thing the zone does.)
  @impl true
  def on_ravel_signal(@trigger, _signals, ctx) do
    if Context.state(ctx) == :armed, do: {[{:timer, :explode, 0}], :spent}, else: :ok
  end

  def on_ravel_signal(_spell4_id, _signals, _ctx), do: :ok

  # Disarmed: nothing of it is left.
  @impl true
  def on_activate(_player, _unit, :activate, ctx) do
    if Context.state(ctx) == :armed, do: {[{:despawn, :self}], :spent}, else: :ok
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok
end

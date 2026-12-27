defmodule BezgelorWorld.Scripts.SnowfadeTeslaWires do
  @moduledoc """
  The two coils on the table behind Alchemist Vikmos in Snowfade Grounds (Whitevale): "Tesla Wire 1" and "2" (Creature2
  21048 and 21049, "Mordesh Science Flavor"). Lightning goes over between them for 3.6 s of every 6 s, with or without a
  quest: a recording of the live game shows it before 5054's hand-in, during "Some Testing Required" (5057) and after it
  (https://www.youtube.com/watch?v=docx-U2J2H0&t=2570 and &t=3070; GitHub #2465).

  The wires carry their sparks as a captured effect (the end of the model Energy_SoriumCatalyst's beam). The lightning is the
  beam itself, a model no spell of the client's draws: a unit that looks like it, set on the second wire towards the first
  and as long as the way between them. It is there only while a player is near (docs/design/designed-values.md, Quests).
  """
  use BezgelorWorld.Script, creature: 21_049, range: 100.0

  alias BezgelorWorld.Script.Context

  # Electric Wave Flavor: a unit with no part of its own in any fight, drawn as Energy_SoriumCatalyst_CrystalsBeam.
  @unit 48_231
  @beam_display 29_351
  # From the second wire to the first, 3.6 m of the model's 8.4 m.
  @yaw 4.195
  @scale 0.43
  # The client goes on drawing a unit for about a second after it is taken away: 3.6 s in view.
  @lit_ms 2_600
  @period_ms 6_000

  @impl true
  def on_load(_ctx), do: {[], false}

  # The state: whether the lightning goes.
  @impl true
  def on_enter_range(_player, ctx) do
    if state(ctx), do: :ok, else: {strike(), true}
  end

  @impl true
  def on_timer(:strike, _data, ctx) do
    if Enum.any?(Context.players(ctx), &Context.in_range?(ctx, &1.guid)),
      do: {strike(), true},
      else: {[], false}
  end

  def on_timer(:out, _data, _ctx), do: [{:despawn, {:spawned, :arc}}]

  defp strike do
    [
      {:spawn, @unit, :self,
       %{tag: :arc, display_info: @beam_display, scale: @scale, yaw: @yaw, keep_height: true}},
      {:set_flags, {:spawned, :arc}, %{untargetable: true}},
      {:timer, :out, @lit_ms},
      {:timer, :strike, @period_ms}
    ]
  end
end

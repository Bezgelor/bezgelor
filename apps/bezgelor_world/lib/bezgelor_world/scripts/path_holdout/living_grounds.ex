defmodule BezgelorWorld.Scripts.PathHoldout.LivingGrounds do
  @moduledoc """
  The ground that opens under a Soldier in "HOLDOUT: Terrible Tremors" (3177, and its Dominion twin 3224): the invisible
  "Grimwort - Base - Grimvault - M3177" (Creature2 53547), as the Base of the quest's Terrain Tremors
  (`BezgelorWorld.Scripts.TerrainTremors.Base`) is.

  It casts "Living Grounds - Holdout Version 2 - M3177" (Spell4 57840) where it stands: a circle, 1.5 s, which holds who
  is still in it for 2 s, hurts them, and puts a Grimwort (52647) under each for those 2 s (the spell's own rows). Then it
  is gone. The holdout (`BezgelorWorld.Scripts.PathHoldout`) puts it where a player stands 6 s after "Version 1" (57841).
  """
  use BezgelorWorld.Script, creature: [53_547]

  @living_grounds 57_840
  # The 2 s of the spell's rows, and a little.
  @stays_ms 2_500

  @impl true
  def on_load(_ctx) do
    {[
       # Nobody can fight or hit it: it is only the ground the Grimwort grows from.
       {:set_flags, :self, %{passive: true, stationary: true, invulnerable: true, untargetable: true}},
       {:cast, :self, @living_grounds, :self}
     ], nil}
  end

  @impl true
  def on_cast_completed(@living_grounds, _hit, _ctx), do: [{:timer, :closes, @stays_ms}]
  def on_cast_completed(_spell4_id, _hit, _ctx), do: :ok

  @impl true
  def on_timer(:closes, _data, _ctx), do: [{:despawn, :self}]
  def on_timer(_name, _data, _ctx), do: :ok
end

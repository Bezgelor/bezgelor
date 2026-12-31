defmodule BezgelorWorld.Scripts.PathHoldout.LivingGrounds do
  @moduledoc """
  The ground that opens under a Soldier in "HOLDOUT: Terrible Tremors" (3177, and its Dominion twin 3224): the invisible
  "Grimwort - Base - Grimvault - M3177" (Creature2 53547), as the Base of the quest's Terrain Tremors
  (`BezgelorWorld.Scripts.TerrainTremors.Base`) is.

  It casts "Living Grounds - Holdout Version 2 - M3177" (Spell4 57840) where it stands: a circle, 1.5 s, which holds who
  is still in it for 2 s, hurts them, and puts a Grimwort (52647) under each for those 2 s. The hold and the hurt are the
  spell's own rows; its SummonCreature row is left to the script of a unit that has one, so the Grimwort is put here. It
  does not fight and cannot be hurt, so it gives no loot, no experience and no quest credit. Then both are gone. The holdout (`BezgelorWorld.Scripts.PathHoldout`) puts it where a player stands 6 s after "Version 1" (57841).
  """
  use BezgelorWorld.Script, creature: [53_547]

  alias BezgelorWorld.Script.Context

  @living_grounds 57_840
  @grimwort 52_647
  # The 2 s of the spell's rows.
  @holds_ms 2_000

  @impl true
  def on_load(_ctx) do
    {[
       # Nobody can fight or hit it: it is only the ground the Grimwort grows from.
       {:set_flags, :self,
        %{passive: true, stationary: true, invulnerable: true, untargetable: true}},
       {:cast, :self, @living_grounds, :self}
     ], nil}
  end

  @impl true
  def on_cast_completed(@living_grounds, hit, ctx) do
    caught = for guid <- hit, %{position: at} <- [Context.player(ctx, guid)], do: at

    grimworts =
      for at <- caught, do: {:spawn, @grimwort, at, %{tag: :grimwort, ground: true, birth: true}}

    grimworts ++
      [
        {:set_flags, {:spawned, :grimwort},
         %{
           passive: true,
           stationary: true,
           invulnerable: true,
           no_loot: true,
           no_experience: true
         }},
        {:auto_attack, {:spawned, :grimwort}, false},
        {:timer, :closes, @holds_ms}
      ]
  end

  def on_cast_completed(_spell4_id, _hit, _ctx), do: :ok

  @impl true
  def on_timer(:closes, _data, _ctx), do: [{:despawn, :self}]
  def on_timer(_name, _data, _ctx), do: :ok

  # Its Grimworts go with it, also when the holdout ends and takes it away before its time.
  @impl true
  def on_unload(_ctx), do: [{:despawn, {:spawned, :grimwort}}]
end

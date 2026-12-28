defmodule BezgelorWorld.Scripts.SnowtronSnowball do
  @moduledoc """
  **Toss Snowball** (Spell4 80191, "Toss Snowball - Winterfest Public Event - Vs Snowtron", the spell
  the Snowtron Smash's objectives ask for): a 0.25 s cast with a 10 m reach and a 3 s cooldown.

  No client table hands it to a player: the server puts it on the event tracker, as the button of the
  throwing objective (4809 in Illium, 4869 in Thayd), with the definition's `abilities`
  (`BezgelorWorld.PublicEvent.Definitions`). A retail recording of December 2015 shows it there. The
  client aims it at the ground, so a cast names no target.

  Its effects are a Proxy (80274 "Proxy Effects 1", whose rows are its Fluff and the Proxies 80295
  "Proxy Effects 2" and 80300 "Snowball Reflect") and a RavelSignal: nothing in the server applies
  a snowball to a public event unit, and the Snowtron cannot be damaged as a creature (it is a
  passive, invulnerable event unit). So the script is the spell's effect here: every snowball a
  player throws at a Snowtron in the ring tells it (`{:signal, {:creature, guid}, :snowball, ...}`),
  and the Snowtron's own script (`BezgelorWorld.Scripts.SnowtronSmash`) counts the hit and drains the
  meter the pilot objective shows. Designed, docs/design/designed-values.md, "Public events".
  """
  use BezgelorWorld.Script, spell: 80_191

  alias BezgelorWorld.Script.Context

  @snowtron 70_852
  @snowtron_thayd 70_853
  @snowtrons [@snowtron, @snowtron_thayd]

  # The spell's own reach (Spell4 80191 max_range 10): a cast counts no further than it lands.
  @reach 10.0

  @doc "The spell a player throws at a Snowtron."
  def spell, do: 80_191

  @doc "The Creature2 ids of the Snowtrons a snowball counts against."
  def snowtrons, do: @snowtrons

  @impl true
  def on_cast(player, _spell, targets, ctx) do
    case snowtron_in_reach(player, targets, ctx) do
      [] ->
        :ok

      [unit | _] ->
        [{:signal, {:creature, unit.guid}, :snowball, %{player: player}}]
    end
  end

  # The Snowtron the throw hits: the one the client aimed at when it is a Snowtron in reach, else the
  # nearest Snowtron in reach (a cast the client resolves on the enemy it faces sends no target).
  defp snowtron_in_reach(player, targets, ctx) do
    aimed =
      for guid <- targets,
          %{creature_id: id} = unit <- [Context.creature(ctx, guid)],
          id in @snowtrons,
          unit.alive?,
          do: unit

    case aimed do
      [_ | _] ->
        aimed

      [] ->
        case Context.player(ctx, player) do
          %{position: at} ->
            for snowtron <- @snowtrons,
                unit <- Context.creatures(ctx, snowtron),
                unit.alive? and Context.distance(unit.position, at) <= @reach,
                do: unit

          _ ->
            []
        end
    end
  end
end

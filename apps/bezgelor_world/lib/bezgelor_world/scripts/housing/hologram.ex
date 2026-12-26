defmodule BezgelorWorld.Scripts.Housing.Hologram do
  @moduledoc """
  The Dominion Hologram (HousingPlugItem 314) and the Exile Hologram (392), 1x1 plot plugs (GitHub #1020). A finished
  plug stands a Hologram Projector and a Hologram on the cell's stand (`BezgelorWorld.Housing.Plugs.prop_units/2`).
  Research: `docs/research/2026-12-23-housing-useful-plugs.md`.

  **From the client tables** (reference): the Hologram's display group holds 45 people for one plug and 42 for the
  other, its action set draws it as a hologram, and the projector is used with the plain Activate (Spell4 116).

  **Designed** (docs/design/designed-values.md, "Dominion and Exile Hologram"): a use of the projector shows another
  of them. What a use did in the original game is not known. Logs `[Script] Hologram`.
  """
  use BezgelorWorld.Script, map: 1229

  alias BezgelorWorld.Scripts.Housing.PlugUnits

  # Projector => its hologram.
  @holograms %{40_227 => 40_229, 50_333 => 59_933}
  # A hologram is within this of its projector, and the next plot's is farther (m).
  @reach 6.0

  @doc "Each Hologram Projector's Creature2 id => its Hologram's."
  def holograms, do: @holograms

  @impl true
  def on_activate(%{guid: player}, %{creature_id: id, guid: projector, position: at}, kind, ctx)
      when is_map_key(@holograms, id) and kind in [:activate, :plain] do
    hologram = Map.fetch!(@holograms, id)

    case PlugUnits.nearest(ctx, hologram, at, @reach) do
      %{guid: shown, position: position} = unit ->
        [
          {:log, :info, "#{player} changed the hologram of projector #{projector}"},
          {:despawn, shown},
          {:spawn, hologram, position,
           tag: {:hologram, projector}, yaw: elem(unit.rotation, 0), keep_height: true},
          PlugUnits.watch(projector)
        ]

      nil ->
        :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer({:watch, projector}, _data, ctx),
    do: PlugUnits.watched(ctx, projector, [{:hologram, projector}])

  def on_timer(_name, _data, _ctx), do: :ok
end

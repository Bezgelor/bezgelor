defmodule BezgelorWorld.Scripts.Housing.LowGravPad do
  @moduledoc """
  The Low-Grav Pad (HousingPlugItem 102, a 1x1 plot plug; GitHub #1020) lets its players jump sky-high (text
  360655). A finished plug stands its Center Pad (Creature2 41177) and its three
  Edge Pads (41178) on the cell's pads (`BezgelorWorld.Housing.Plugs.prop_units/2`).
  Research: `docs/research/2026-12-24-housing-scenery-plugs.md`.

  **From the client tables** (reference): the pads are not used, they have no spell to press. Spell4 33816 "Low Grav Pad -
  Housing Private Plug" lasts until it is taken off: 15 times the jump height, 1.5 times gravity and 1.5 times the speed.
  The pads' models have a still and a working state.

  **Designed** (docs/design/designed-values.md, "Low-Grav Pad"): stepping on any of the four pads gives it. It stays
  while the player is over the plot, at any height, and until they are down again if they leave it in the air; a pad works
  while someone stands on it. Logs `[Script] LowGravPad`.
  """
  use BezgelorWorld.Script, map: 1229

  alias BezgelorWorld.Script.Context

  @center 41_177
  @edge 41_178
  @low_grav 33_816
  @look_ms 250
  # How often a residence without a pad is looked at (ms).
  @idle_ms 1_000
  # The reach of a pad (m): from its middle on the level, and from a little under it to over its raised end.
  @pad_radius 2.2
  @pad_below 1.5
  @pad_above 2.5
  # Half a 1x1 plot (m), and how far over its ground a player who has left it is still in the air.
  @half_plot 16.0
  @down 3.0
  # StandState State0 and State1.
  @still 3
  @working 4

  @doc "The Center Pad's and the Edge Pads' Creature2 ids."
  def pads, do: [@center, @edge]

  @doc "Spell4 33816, Low Grav Pad."
  def low_grav, do: @low_grav

  @doc "Does a player at `position` stand on the pad at `pad`?"
  @spec on_pad?(tuple(), tuple()) :: boolean()
  def on_pad?({x, y, z}, {px, py, pz}) do
    dy = y - py

    (x - px) ** 2 + (z - pz) ** 2 <= @pad_radius ** 2 and dy >= -@pad_below and dy <= @pad_above
  end

  @doc "Does a player at `position` keep the low gravity of the plot whose Center Pad is at `center`?"
  @spec keeps?(tuple(), tuple()) :: boolean()
  def keeps?({x, y, z}, {cx, cy, cz}),
    do: (abs(x - cx) <= @half_plot and abs(z - cz) <= @half_plot) or y - cy > @down

  # `light`: player => their plot's Center Pad. `working`: the pads somebody stands on.
  @impl true
  def on_load(_ctx),
    do: {[{:timer, :low_grav, @look_ms}], %{light: %{}, working: MapSet.new()}}

  @impl true
  def on_timer(:low_grav, _data, ctx) do
    %{light: light, working: was} = Context.state(ctx)
    centers = Context.creatures(ctx, @center)

    if centers == [] and light == %{} do
      {[{:timer, :low_grav, @idle_ms}], %{light: %{}, working: MapSet.new()}}
    else
      pads = if centers == [], do: [], else: centers ++ Context.creatures(ctx, @edge)

      players =
        for %{alive?: true} = p <- Context.players(ctx), into: %{}, do: {p.guid, p.position}

      stood =
        for {player, at} <- players, pad <- pads, on_pad?(at, pad.position), do: {player, pad}

      working = MapSet.new(stood, fn {_player, pad} -> pad.guid end)
      here = MapSet.new(pads, & &1.guid)

      come =
        for {player, pad} <- stood, not is_map_key(light, player), into: %{} do
          {player, Enum.min_by(centers, &Context.distance(&1.position, pad.position)).guid}
        end

      at_center = Map.new(centers, &{&1.guid, &1.position})

      {stay, gone} =
        Enum.split_with(light, fn {player, center} ->
          is_map_key(players, player) and is_map_key(at_center, center) and
            keeps?(players[player], at_center[center])
        end)

      actions =
        for({player, _} <- gone, do: {:remove_aura, player, @low_grav}) ++
          for({player, _} <- come, do: {:apply_aura, player, @low_grav}) ++
          for(pad <- MapSet.difference(working, was), do: {:keep_stand_state, pad, @working}) ++
          for(
            pad <- MapSet.difference(was, working),
            pad in here,
            do: {:keep_stand_state, pad, @still}
          )

      {actions ++ [{:timer, :low_grav, @look_ms}],
       %{light: Map.merge(Map.new(stay), come), working: working}}
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, same_instance?: true}, _ctx), do: :ok

  def on_remove_from_map(%{type: :player, guid: player}, ctx) do
    state = Context.state(ctx)

    if is_map_key(state.light, player),
      do:
        {[{:remove_aura, player, @low_grav}], %{state | light: Map.delete(state.light, player)}},
      else: :ok
  end

  def on_remove_from_map(_entity, _ctx), do: :ok
end

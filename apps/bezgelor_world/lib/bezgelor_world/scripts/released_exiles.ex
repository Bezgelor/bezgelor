defmodule BezgelorWorld.Scripts.ReleasedExiles do
  @moduledoc """
  The ghosts of the Ghostpyre Plains (Northern Wastes): a Risen Granok (33978) or Risen Aurin (33988), two of the units
  "Moodie Mash" (7083 Dominion, 7084 Exile) counts, leaves a Released one of its race (34133, 34134) where it falls.

  Two recordings of the live game show it 18 times, at every Risen that dies on the screen
  (https://www.youtube.com/watch?v=fDv2jhiOCh0&t=1201, 2014-08-19, and https://www.youtube.com/watch?v=ZkX6_zUPNNc&t=962,
  2015-01-21). The ghost stands over the body, which stays, 0.3 to 0.65 s after the last hit, and says one of two lines in
  the chat and over its head. It does not walk, is friendly, and is gone 6 s after that hit (5.9 to 6.1 s). A Granok says
  305566 or 305567, an Aurin 305577 or 305578, never a line of the other's. Its look, its talking and the blue ghosts that
  rise from it are the client's own (Creature2ActionSet 1211).

  docs/design/designed-values.md, "The Risen and the Released of the Ghostpyre Plains".
  """
  use BezgelorWorld.Script, map: 1658

  alias BezgelorWorld.Script.Context

  # A Risen's Creature2 => {its ghost's, the ghost's lines}
  @ghosts %{
    33_978 => {34_133, [305_566, 305_567]},
    33_988 => {34_134, [305_577, 305_578]}
  }
  @comes_ms 500
  @stays_ms 5_500

  @impl true
  def on_unit_death(%{type: :creature, creature_id: id, guid: risen}, _killer, _ctx)
      when is_map_key(@ghosts, id),
      do: [{:timer, {:comes, risen}, @comes_ms, id}]

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  @impl true
  def on_timer({:comes, risen}, id, ctx) do
    case Enum.find(Context.bodies(ctx, id), &(&1.guid == risen)) do
      %{position: at, rotation: {yaw, _, _}} ->
        {ghost, lines} = @ghosts[id]
        tag = {:ghost, risen}

        [
          {:spawn, ghost, at, tag: tag, yaw: yaw},
          {:say, {:spawned, tag}, {:text_id, Enum.random(lines)}},
          {:timer, {:goes, risen}, @stays_ms}
        ]

      nil ->
        :ok
    end
  end

  def on_timer({:goes, risen}, _data, _ctx), do: [{:despawn, {:spawned, {:ghost, risen}}}]
  def on_timer(_name, _data, _ctx), do: :ok
end

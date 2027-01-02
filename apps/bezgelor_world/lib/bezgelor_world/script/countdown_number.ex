defmodule BezgelorWorld.Script.CountdownNumber do
  @moduledoc """
  A big orange 3, 2 or 1 that hangs in the world for a second (VisualEffect 46205, 46204 and 46203, the model
  `PRP_Warplots_Numbers_003.m3` and the next two). No client table plays these rows, so the server does.

  It stands at a place, not on a unit: with unit id 0 the client puts an effect at the packet's position, unturned. The
  model is a disc 5.3 m across with its middle at that position, and unturned it looks to the lower z.
  """
  alias BezgelorProtocol.Packets.World.ServerSpellVisualListAdd

  @numbers %{1 => 46_203, 2 => 46_204, 3 => 46_205}

  @doc "The packet that shows the number `n` with its middle at `position`; it goes by itself after a second."
  def show(n, {_x, _y, _z} = position) do
    %ServerSpellVisualListAdd{
      effects: [
        %{
          effect_id: Bitwise.band(System.unique_integer([:positive]), 0xFFFFFFFF),
          unit_id: 0,
          visual_effect_id: Map.fetch!(@numbers, n),
          position: position
        }
      ]
    }
  end
end

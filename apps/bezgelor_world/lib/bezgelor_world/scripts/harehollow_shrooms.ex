defmodule BezgelorWorld.Scripts.HarehollowShrooms do
  @moduledoc """
  The mushrooms of the Harehollow Cavern behind Celestial Falls (Celestion): a Shrink Shroom
  (Creature2 31812, Spell4 35458) halves the player who eats it, small enough for the way in, and
  the Growth Shroom inside (32053, 35703) doubles them. Both effects have no time limit in the
  client's tables, and each only ends by eating the other mushroom: a player who left the cavern
  small stayed small, with no Growth Shroom outside, and one who used Recall inside with the Growth
  Shroom's size stayed twice as tall (GitHub #989).

  So the size goes when the player leaves the cavern, on foot or by Recall. A logout and a change of world
  already end it, as they end every aura of this kind. A teleport within the world does not: Recall to a
  place in Celestion or Thayd keeps the unit and what is on it (`BezgelorProtocol.Teleport`). Nor does death,
  but a player who revives outside the cavern is their own size again within a second. Designed,
  docs/design/designed-values.md, "Harehollow".

  **The cavern's bounds.** The WorldZone 312 "Harehollow" is no use for this: on the map it is the
  30 m around the Shrink Shrooms only, and the Growth Shroom lies 60 m further, under the ground of
  Celestial Falls (1572), so a rule by zone would give the player their size back in the narrow
  way. The bounds are a box about the shrooms and the creatures of the cavern
  (`creature_spawns.json`: x 673 to 750, y -971 to -951, z -2527 to -2417), with the mouth's Shrink
  Shrooms well inside it. The hill above the cavern (y -941 and up) and the caves below it
  (y -990 and down) are outside.
  """
  use BezgelorWorld.Script, spell: [35_458, 35_703]

  alias BezgelorWorld.Script.Context

  @sizes [35_458, 35_703]

  @x {655.0, 755.0}
  @y {-985.0, -945.0}
  @z {-2_545.0, -2_400.0}

  # The size comes 1 s after the bite (the spells' delayTime 1001).
  @first_look_ms 2_000
  @look_ms 1_000

  @doc "Is this place in the Harehollow Cavern (its mouth with the Shrink Shrooms included)?"
  @spec inside?({number(), number(), number()}) :: boolean()
  def inside?({x, y, z}), do: within?(x, @x) and within?(y, @y) and within?(z, @z)

  defp within?(v, {low, high}), do: v >= low and v <= high

  @impl true
  def on_cast(player, _spell, _targets, _ctx), do: [{:timer, {:look, player}, @first_look_ms}]

  @impl true
  def on_timer({:look, player}, _data, ctx) do
    held = for spell <- @sizes, Context.has_aura?(ctx, player, spell), do: spell

    case Context.player(ctx, player) do
      %{position: position} when held != [] ->
        if inside?(position),
          do: [{:timer, {:look, player}, @look_ms}],
          else: for(spell <- held, do: {:remove_aura, player, spell})

      # Gone or back to their size another way: the next bite looks again.
      _ ->
        :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok
end

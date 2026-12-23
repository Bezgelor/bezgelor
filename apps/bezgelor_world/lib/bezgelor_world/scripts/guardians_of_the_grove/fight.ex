defmodule BezgelorWorld.Scripts.GuardiansOfTheGrove.Fight do
  @moduledoc """
  One turn (two seconds) of the fight between the Strain, the grove's sproutlings and primals, and the Eldan constructs of Guardians of the
  Grove. Pure: `Battle` calls `turn/2` with what it reads from the zone and carries out the answer.

  The creature AI of the zone fights players, not other creatures, so what one side does to the other is worked out here:

    * a unit of the **Strain** that fights no player goes for its prey (`Plan.prey/1`) in its own quadrant and strikes it in reach: the
      strikers the nearest primal, the others the nearest sproutling, each the other when there is none of its own. A construct in reach is
      struck first. One that has nothing left in its quadrant, or hunts players, looks for a player;
    * a **sproutling** works on every one of the Strain within 20 m, those that fight a player too, as its own aura does (Spell4 61244: 5 % of
      the target's maximum health every 2 s; 61265: half its speed). Both auras are of one stack group that holds one (Spell4StackGroup 366),
      so a unit takes the nearest sproutling's alone;
    * what stands for the grove wounds the Strain and does not kill it: at a quarter of its health a unit is left to the players (`left/3`);
    * a **construct** that has walked its way strikes the nearest of the Strain (or of its Anti-Primals) and goes to it.

  A unit is `%{guid, position}` with, for the Strain, `kind`, `quadrant`, `creature_id`, `max_health`, `busy?` (it fights a player) and
  `walking?` (it is still on its way in); for a sproutling `form` and `quadrant`; for a primal `quadrant`; for a construct `creature_id` and
  `walking?`.
  """

  alias BezgelorWorld.Scripts.GuardiansOfTheGrove.Plan

  # Spell4 61244 and 61265: their range (Spell4AoeTargetConstraints 580), the share of health and the slow.
  @aura_range 20.0
  @aura_share 0.05
  @aura_slow 0.5

  # How near a unit goes to what it strikes, and how far its blow reaches (designed).
  @stand_off 2.5
  @reach 4.5
  # What the grove's own leave of a unit of the Strain or an Anti-Primal: the last quarter is the players' (designed).
  @left_to_players 0.25
  # How far a construct looks for something to strike.
  @construct_sight 40.0

  @type order :: %{to: non_neg_integer(), slowed?: boolean(), at: {number(), number(), number()}}

  @doc """
  The turn's outcome: `hits` (`%{guid => damage}`), `moves` (`[{guid, position, speed}]`), `hunts` (the Strain's units that look for a
  player), and `orders`, which the next turn takes back, so that a unit is sent to its prey once and again only when that changed.
  """
  @spec turn(map(), %{non_neg_integer() => order()}) :: %{
          hits: map(),
          moves: [tuple()],
          hunts: [non_neg_integer()],
          orders: map()
        }
  def turn(field, orders \\ %{}) do
    start = %{hits: %{}, moves: [], hunts: [], orders: %{}}

    start
    |> auras(field)
    |> strain(field, orders)
    |> constructs(field, orders)
    |> Map.update!(:moves, &Enum.reverse/1)
    |> Map.update!(:hunts, &Enum.reverse/1)
  end

  @doc """
  The health a unit has left after the turn's `amount`. One that stands for the grove (`:grove`) can fall. One of the Strain (`:strain`) is
  never brought under a quarter of its health by sproutlings and constructs: the rest is the players'.
  """
  @spec left(%{health: number(), max_health: number()}, number(), :grove | :strain) ::
          non_neg_integer()
  def left(%{health: health}, amount, :grove), do: max(health - amount, 0)

  def left(%{health: health, max_health: full}, amount, :strain),
    do: (health - amount) |> max(ceil(full * @left_to_players)) |> min(health)

  # -- the sproutlings' auras --------------------------------------------------------------------

  defp auras(acc, %{strain: strain} = field) do
    for unit <- strain, aura(unit, field) == :offensive, reduce: acc do
      acc -> hit(acc, unit.guid, ceil(unit.max_health * @aura_share))
    end
  end

  # The form of the sproutling whose aura is on `unit`: the nearest offensive or defensive one within range.
  defp aura(unit, field) do
    field.sproutlings
    |> Enum.filter(&(&1.form in [:offensive, :defensive]))
    |> nearest(unit.position, @aura_range)
    |> case do
      nil -> nil
      sproutling -> sproutling.form
    end
  end

  # -- the Strain ----------------------------------------------------------------------------------

  defp strain(acc, field, orders) do
    for unit <- field.strain, not unit.busy?, not unit.walking?, reduce: acc do
      acc ->
        struck = nearest(field.constructs, unit.position, @reach)

        cond do
          Plan.prey(unit.kind) == :players ->
            hunt(acc, unit)

          struck != nil ->
            hit(acc, struck.guid, Plan.blow(unit.creature_id))

          prey = prey(unit, field) ->
            go_for(acc, unit, prey, aura(unit, field) == :defensive, orders)

          true ->
            hunt(acc, unit)
        end
    end
  end

  defp hunt(acc, unit), do: %{acc | hunts: [unit.guid | acc.hunts]}

  defp prey(unit, field) do
    primals = Enum.filter(field.primals, &(&1.quadrant == unit.quadrant))
    sproutlings = Enum.filter(field.sproutlings, &(&1.quadrant == unit.quadrant))

    {first, second} =
      if Plan.prey(unit.kind) == :primals,
        do: {primals, sproutlings},
        else: {sproutlings, primals}

    nearest(first, unit.position, :infinity) || nearest(second, unit.position, :infinity)
  end

  # -- the constructs ------------------------------------------------------------------------------

  defp constructs(acc, field, orders) do
    foes = field.strain ++ Map.get(field, :anti_primals, [])

    for unit <- field.constructs,
        not unit.walking?,
        foe = nearest(foes, unit.position, @construct_sight),
        reduce: acc do
      acc -> go_for(acc, unit, foe, false, orders)
    end
  end

  # -- a blow, or the way to it ---------------------------------------------------------------------

  defp go_for(acc, unit, prey, slowed?, orders) do
    if dist(unit.position, prey.position) <= @reach do
      hit(acc, prey.guid, Plan.blow(unit.creature_id))
    else
      order = %{to: prey.guid, slowed?: slowed?, at: unit.position}
      acc = put_in(acc.orders[unit.guid], order)

      # Under way already: the same prey at the same pace, and it has moved since. (One that stands where it stood is sent again: a fight
      # with a player that has ended left it there.)
      case orders[unit.guid] do
        %{to: to, slowed?: ^slowed?, at: at} when to == prey.guid ->
          if dist(at, unit.position) > 0.5, do: acc, else: send_to(acc, unit, prey, slowed?)

        _ ->
          send_to(acc, unit, prey, slowed?)
      end
    end
  end

  defp send_to(acc, unit, prey, slowed?) do
    pace = Plan.speed(unit.creature_id) * if(slowed?, do: @aura_slow, else: 1.0)
    %{acc | moves: [{unit.guid, beside(unit.position, prey.position), pace} | acc.moves]}
  end

  defp hit(acc, guid, amount),
    do: update_in(acc.hits, &Map.update(&1, guid, amount, fn n -> n + amount end))

  # -- places ---------------------------------------------------------------------------------------

  @doc "The point on the way from `from` to `to` that is `#{@stand_off}` m short of it, at the height of `to`."
  def beside({fx, _, fz}, {tx, ty, tz}) do
    d = dist({fx, 0, fz}, {tx, 0, tz})

    if d <= @stand_off,
      do: {fx, ty, fz},
      else: {tx + (fx - tx) / d * @stand_off, ty, tz + (fz - tz) / d * @stand_off}
  end

  @doc "The unit of `units` nearest to `position` within `range` (`:infinity` for any), or nil."
  def nearest(units, position, range) do
    units
    |> Enum.map(&{dist(&1.position, position), &1.guid, &1})
    |> Enum.filter(fn {d, _, _} -> d <= range end)
    |> Enum.min_by(fn {d, guid, _} -> {d, guid} end, fn -> nil end)
    |> case do
      nil -> nil
      {_, _, unit} -> unit
    end
  end

  @doc "The distance over the ground."
  def dist({x1, _, z1}, {x2, _, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (z1 - z2) * (z1 - z2))
end

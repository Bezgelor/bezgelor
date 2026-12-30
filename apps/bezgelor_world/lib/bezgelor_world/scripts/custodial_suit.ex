defmodule BezgelorWorld.Scripts.CustodialSuit do
  @moduledoc """
  The custodial suit's work: whoever wears one takes waste off the wasteoids they touch, as much as they can carry, and
  brings it to an intake; without a suit a wasteoid burns. Two scripts have it, `BezgelorWorld.Scripts.Housing.PriceOfCleanEnergy`
  (challenge 1114) and `BezgelorWorld.Scripts.AntiPrimalAntics` (quest 10014): the client has the suit, the wasteoids and
  their spells once for each, built alike.

  Pure: a script gives its own ids and numbers (`t:t/0`), says where its wasteoids are and who touches which, and gets
  the actions back. What the waste counts for is the script's own.
  """

  alias BezgelorWorld.Script.Context

  @typedoc """
  The spells of one suit:

    * `suit`, `waste`: the auras of the suit, and of one stack of waste;
    * `suit_ms`: how long a suit's charge lasts when the script sets it; nil: the suit's own spell decides;
    * `wasteoids`: Creature2 id => `%{stacks: the most it gives, circle: the spell that draws its reach}`;
    * `burst`: the spell a wasteoid goes with;
    * `most`: the stacks one player carries; `reach`: a wasteoid's (m); `harm`: the share of their health a player
      without a suit loses.
  """
  @type t :: %{
          suit: pos_integer(),
          waste: pos_integer(),
          suit_ms: pos_integer() | nil,
          wasteoids: %{pos_integer() => %{stacks: pos_integer(), circle: pos_integer()}},
          burst: pos_integer(),
          most: pos_integer(),
          reach: float(),
          harm: float()
        }

  @doc "The actions of units that take no part in a fight and give nothing."
  def bystanders(units) do
    [
      {:set_flags, units,
       %{
         passive: true,
         stationary: true,
         invulnerable: true,
         no_loot: true,
         no_experience: true
       }},
      {:auto_attack, units, false}
    ]
  end

  @doc "A wasteoid `unit` of Creature2 `id` that has just come: it hovers with its circle drawn."
  def hover(suit, unit, id) do
    bystanders(unit) ++
      [
        {:cast, unit, suit.wasteoids[id].circle, :self, visual_only: true, keep_aura_open: true}
      ]
  end

  @doc "A wasteoid that was touched goes."
  def burst(suit, unit) do
    [
      {:cast, unit, suit.burst, :self, visual_only: true},
      {:set_flags, unit, %{invulnerable: false}},
      {:kill, unit}
    ]
  end

  @doc """
  What becomes of player `p` and the wasteoids they touch, `[{unit, Creature2 id}]`: `{actions, the units taken}`. With a
  suit they carry off what still fits on the `carried` stacks, and one who is full leaves the rest alone; without one the
  first burns them.
  """
  def touch(suit, p, true, carried, touched) do
    {actions, {_carried, taken}} =
      Enum.flat_map_reduce(touched, {carried, []}, fn {unit, id}, {carried, taken} ->
        case min(suit.wasteoids[id].stacks, suit.most - carried) do
          0 ->
            {[], {carried, taken}}

          stacks ->
            {List.duplicate({:apply_aura, p.guid, suit.waste}, stacks) ++ burst(suit, unit),
             {carried + stacks, [unit | taken]}}
        end
      end)

    {actions, taken}
  end

  def touch(_suit, _p, false, _carried, []), do: {[], []}

  def touch(suit, p, false, _carried, [{unit, _id} | _]),
    do: {[{:hurt, p.guid, round(p.max_health * suit.harm), nil} | burst(suit, unit)], [unit]}

  @doc "The suit off a player, and the waste that goes with it."
  def strip(suit, ctx, guid) do
    for spell <- [suit.waste, suit.suit],
        Context.has_aura?(ctx, guid, spell),
        do: {:remove_aura, guid, spell}
  end

  @doc "Is the charge of a suit put on, or last charged, at `since` used up at `now` (ms)?"
  def run_down?(%{suit_ms: nil}, _since, _now), do: false
  def run_down?(%{suit_ms: ms}, since, now), do: now - since >= ms
end

defmodule BezgelorMod.Rulesets.Beasts do
  @moduledoc """
  The wildlife a Boaring Adventure hunts. Boars alone are not enough: a kill pays nothing at a creature four levels below
  the hunter, and cuboars and warpigs are placed at few levels. So each side has a list of kinds of beast, its own
  zones and the ones both sides share taken together, that leaves no level from 6 to 50 without one
  (`test/beasts_test.exs`).

  A kind is a UnitRace of the client's creature table (Creature2 `unitRaceId`), so a creature that is added later counts
  without a change here.
  """

  alias BezgelorData.Store

  # UnitRace ids.
  @pumera 32
  @buzzbing 97
  @canimid 115
  @razortail 139
  @cuboar 142
  @chompacabra 163
  @warpig 220

  @kinds %{
    "exile" => [@buzzbing, @canimid, @chompacabra, @pumera],
    "dominion" => [@cuboar, @warpig, @razortail, @pumera]
  }

  @exile 167
  @dominion 166

  @doc "The side of a character's faction, as it is kept with its run."
  @spec side(integer() | nil) :: String.t() | nil
  def side(@exile), do: "exile"
  def side(@dominion), do: "dominion"
  def side(_faction_id), do: nil

  @doc "The kinds of beast a side hunts, as UnitRace ids."
  @spec kinds(String.t() | nil) :: [pos_integer()]
  def kinds(side), do: Map.get(@kinds, side, [])

  @doc "Is the creature (Creature2) one that `side` hunts? Reads memory only."
  @spec hunted?(integer() | nil, String.t() | nil) :: boolean()
  def hunted?(creature_id, side) when is_integer(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, %{unitRaceId: kind}} -> kind in kinds(side)
      _ -> false
    end
  end

  def hunted?(_creature_id, _side), do: false
end

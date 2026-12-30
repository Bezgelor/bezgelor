defmodule BezgelorWorld.Housing.Expeditions do
  @moduledoc """
  The expeditions of the housing plots: the plugs whose tooltip (text 375437) promises a small dungeon
  for one to five players of whatever level. Each is an instanced map of its own, entered from the plug's portal on the plot.

  ## What they have in common

    * **The way in** (`plug_units/0`): the client's own entrance unit in the mouth, on the pad or by the ship
      the plug draws. The owner, the group and any visitor use it. Its instance document
      (`BezgelorData.Instances`, an entrance of the kind `housing_portal`) says where it leads.
    * **One run for each group** (`BezgelorWorld.Instances`): a group shares one, a player without a group has
      their own, whoever's plot they came from.
    * **The way out** leads back to the plot and the place in it the player came from
      (`BezgelorWorld.Housing.PlotReturn`).
    * **The level** of the run is its group's (`run_level/2`), and the creatures get stronger with every
      further player (`health_scale/1`, `damage_scale/1`).
    * **The reward**: the pay of the public event, renown (`renown/2`) and the expedition's reward bag (`bag`), for each
      player in a run that ends well, every time. What keeps a player from running them without end is the limit on new
      instances (`Instances.Rules.creation_limit/0`, 10 in an hour), as in the game: "you can only enter the
      instance 10 times per hour" (a player of 2015-05-21). A run that has ended is not played again: who
      comes back in once it is empty begins a new one (`Instances.finished/1`), which counts.

  The numbers are designed (`docs/design/designed-values.md`, "Housing expeditions").
  """

  alias BezgelorWorld.Instances.Rules

  @instance_portal 14

  # Where each entrance stands in its plug's cell: the offset from the cell's centre and ground, and the
  # facing, as `BezgelorWorld.Housing.Plugs` has them. The client's data names the units and draws the mouth,
  # the stairs or the pad; the places are ours, on the measured floors of the cells. The vortex is drawn round
  # its middle, so it hangs at the middle of the opening. `display` 0 is the unit's own.
  @expeditions [
    # The mouth of the cave looks along +z; its floor is 1.8 m up and its roof 4.2 m.
    %{
      name: "Creepy Cave",
      plug: 503,
      plug_world: 2180,
      world: 1895,
      event: 333,
      bag: 31_477,
      entrance: %{creature: 50_161, offset: {0.5, 2.9, 2.5}, yaw: 3.142}
    },
    # The gate stands at the top of the plug's stairs and looks along -z.
    %{
      name: "Kel Voreth Underforge",
      plug: 309,
      plug_world: 1893,
      world: 1892,
      event: 319,
      bag: 31_444,
      entrance: %{creature: 39_528, offset: {-0.3, 3.9, -4.3}, yaw: 0.0}
    },
    # The vortex stands on the plug's pad.
    %{
      name: "Abandoned Eldan Test Lab",
      plug: 310,
      plug_world: 1903,
      world: 1894,
      event: 330,
      bag: 31_478,
      entrance: %{creature: 40_887, offset: {1.3, 0.44, -1.6}, yaw: 0.0}
    },
    # The ship's hatch, over the landing pad: it is used, not walked into. The unit draws nothing of its own.
    %{
      name: "Mayday",
      plug: 504,
      plug_world: 1927,
      world: 1901,
      event: 337,
      bag: 31_476,
      entrance: %{creature: 50_164, offset: {1.5, 5.2, 2.0}, yaw: 0.0}
    },
    # The vortex hangs in the mouth of the plug's cave. No reward bag: its script pays for the soup, and there is nothing for
    # less than silver ("gives you 500 renown every time if you at least do silver medals", a player of 2015-10-13).
    %{
      name: "The Melting Pot",
      plug: 341,
      plug_world: 1938,
      world: 1896,
      event: 331,
      bag: nil,
      renown_from: 2,
      entrance: %{creature: 40_917, offset: {4.8, 2.0, 2.5}, yaw: 0.0}
    }
  ]

  @doc "The expeditions, each its plug, the plug's world, the map, the public event, the reward bag (or nil) and the entrance."
  @spec all() :: [map()]
  def all, do: @expeditions

  @doc "The expedition whose map is `world_id`, or nil."
  @spec for_world(non_neg_integer() | nil) :: map() | nil
  def for_world(world_id), do: Enum.find(@expeditions, &(&1.world == world_id))

  @doc "The entrances as `BezgelorWorld.Housing.Plugs` takes the units of a plug: `%{plug world => [unit]}`."
  @spec plug_units() :: %{pos_integer() => [map()]}
  def plug_units do
    for e <- @expeditions, into: %{} do
      {e.plug_world,
       [
         %{
           kind: :expedition_portal,
           creature_id: e.entrance.creature,
           offset: e.entrance.offset,
           yaw: e.entrance.yaw,
           entity_type: @instance_portal,
           display_info: Map.get(e.entrance, :display, 0),
           spawn: %{keep_height: true}
         }
       ]}
    end
  end

  # "You will get 500 Renown for every Housing Expedition Run" (a player of 2015-10-13).
  @renown 500

  @doc "The renown a run of `expedition` that ended well with `medal` (1 bronze to 3 gold) pays each player."
  @spec renown(map(), 0..3) :: non_neg_integer()
  def renown(expedition, medal),
    do: if(medal >= Map.get(expedition, :renown_from, 0), do: @renown, else: 0)

  # -- the level and the group's size ------------------------------------------------

  @doc """
  The level of a run of `world_id` begun by players of `levels`: the lowest of them, within the levels the
  instance document allows (`level.party`: its creatures' own range). nil for a world whose level is not its
  players'. The players above it are scaled down to it (`BezgelorWorld.LevelScaling`), so a group of mixed
  levels plays the same fight.
  """
  @spec run_level(non_neg_integer(), [pos_integer()]) :: pos_integer() | nil
  def run_level(world_id, levels) do
    case Rules.party_levels(world_id) do
      {min, max} -> levels |> Enum.min(fn -> min end) |> max(min) |> min(max)
      nil -> nil
    end
  end

  # What each player after the first adds: to the health of the creatures and to the damage they deal.
  @health_per_player 0.7
  @damage_per_player 0.08
  @max_players 5

  @doc "How much health the creatures of a run have with `players` in it, against the health for one player."
  @spec health_scale(non_neg_integer()) :: float()
  def health_scale(players), do: 1.0 + @health_per_player * further(players)

  @doc "How much damage the creatures of a run deal with `players` in it, against the damage for one player."
  @spec damage_scale(non_neg_integer()) :: float()
  def damage_scale(players), do: 1.0 + @damage_per_player * further(players)

  defp further(players), do: (players |> max(1) |> min(@max_players)) - 1
end

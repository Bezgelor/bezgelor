defmodule BezgelorMod.DungeonScaling do
  @moduledoc """
  Dungeon and raid scaling: the health and damage of an instance's creatures follow the size of the group that
  created it. AzerothCore's `mod-autobalance`, as a module.

    * Filter `instance_created`: the instance is made for the group's size (every member, in or not) and admits
      that many; its scale comes from the curves. It is fixed for the life of the instance: a player who joins
      the group later cannot enter, and nothing rescales mid-run (design decision 4).
    * Filter `creature_spawn_stats`: each creature of a scaled instance gets the scale as it spawns.

  The curves are written for five players. A map for more is scaled by the group's share of its size, as a size
  out of five (a group of 4 in a raid for 20 counts as a group of 1).

  Settings:

    * `kinds`: the kinds of instance it applies to, comma separated: `dungeon`, `adventure`, `expedition`,
      `raid`.
    * `worlds`: world ids, comma separated; empty means every world of those kinds.
    * `health_curve`, `damage_curve`: group size to multiplier, `"1:0.25,2:0.5,5:1.0"`.
    * `scale_players_level`: ask the client to scale the players to the instance's level, as a rallied run does.

  Creatures a boss's script spawns after the instance has loaded are not scaled; a script's own health and
  damage tuning of a scaled creature is multiplied by its scale.
  """

  use Bezgelor.Module,
    id: :dungeon_scaling,
    name: "Dungeon and raid scaling",
    version: "1.0.0",
    hook_api: "~> 1.0",
    summary: "Dungeons and raids scale their creatures to the size of the group that enters.",
    url: "https://dred.bezgelor.com/modules/dungeon_scaling"

  alias Bezgelor.Hooks.{InstanceCreated, SpawnStats}
  alias BezgelorMod.DungeonScaling.Curve

  # The group size the curves are written for.
  @reference_size 5

  @impl true
  def hooks, do: [filter: [instance_created: 50, creature_spawn_stats: 50]]

  @impl true
  def settings do
    [
      kinds: [
        type: :string,
        default: "dungeon,adventure,expedition,raid",
        doc:
          "Kinds of instance it applies to, comma separated: dungeon, adventure, expedition, raid"
      ],
      worlds: [
        type: :string,
        default: "",
        doc: "World ids it is limited to, comma separated; empty: every world of those kinds"
      ],
      health_curve: [
        type: :string,
        default: "1:0.25,2:0.5,3:0.7,4:0.85,5:1.0",
        doc: "Health multiplier by group size"
      ],
      damage_curve: [
        type: :string,
        default: "1:0.4,2:0.6,3:0.8,4:0.9,5:1.0",
        doc: "Damage multiplier by group size"
      ],
      scale_players_level: [
        type: :boolean,
        default: false,
        doc: "Ask the client to scale players to the instance's level"
      ]
    ]
  end

  @impl true
  def filter(:instance_created, %InstanceCreated{} = i, %{settings: s}) do
    if applies?(i, s) do
      size = min(i.group_size, i.capacity)
      shared = max(round(size * @reference_size / i.capacity), 1)
      health = Curve.value(Curve.parse(s.health_curve), shared)
      damage = Curve.value(Curve.parse(s.damage_curve), shared)

      %{
        i
        | capacity: size,
          scale:
            if(health == 1.0 and damage == 1.0, do: nil, else: %{health: health, damage: damage}),
          forces_level_scaling: i.forces_level_scaling or s.scale_players_level
      }
    else
      i
    end
  end

  def filter(
        :creature_spawn_stats,
        %SpawnStats{instance: %{scale: %{health: h, damage: d}}} = st,
        _ctx
      ),
      do: %{st | health_mult: st.health_mult * h, damage_mult: st.damage_mult * d}

  def filter(:creature_spawn_stats, %SpawnStats{} = st, _ctx), do: st

  defp applies?(%InstanceCreated{kind: kind, world_id: world}, s) do
    kind_listed?(kind, s.kinds) and
      (words(s.worlds) == [] or Integer.to_string(world) in words(s.worlds))
  end

  defp kind_listed?(kind, kinds), do: Atom.to_string(kind) in words(kinds)

  defp words(text), do: for(w <- String.split(text, ","), w = String.trim(w), w != "", do: w)
end

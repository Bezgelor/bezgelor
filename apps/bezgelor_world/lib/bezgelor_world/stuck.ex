defmodule BezgelorWorld.Stuck do
  @moduledoc """
  The rules of `/c stuck` (docs/design/player-commands.md): when a player may use it, how long
  they wait, how they are cancelled and where they end up. Pure functions over plain maps;
  the wait itself runs in the zone instance (`BezgelorWorld.Zone.CommandHooks`) and the move
  is the ordinary teleport (`BezgelorProtocol.Teleport`).

  ## The command

  `/c stuck` asks to be moved to a safe place. The player must then stand still for
  `wait_ms/0` (10 s): moving more than `move_tolerance/0` units from where they asked, or
  taking damage, cancels it. It cannot be used while dead, in combat, in an instance while
  anyone in it is fighting, in a battleground, or again within `cooldown_ms/0` (5 min) of a
  move. Every value is a designed one (docs/design/designed-values.md, "Player commands").

  ## Where the player goes

  The first that applies:

  1. **Open world: a Holo-Crypt** of the same world, the nearest of the player's region first
     (`BezgelorWorld.HoloCrypt.open_world/1`,
     the place "Wake at Holo-Crypt" uses: the Holo-Crypts of the client's maps the player's side may
     use, and the Transmat Terminals only in a region without one; GitHub #100), except in a world with one way in
     (`@shut_in_worlds`), where a place inside is no way out. **Instance: the instance's start**, so a group
     stays together (a deviation from "bind point first", which would take the player out of
     the dungeon).
  2. The player's **bind point**.
  3. The **zone's entry**: the nearest start location of the game in this world (where new
     characters appear), else the first WorldLocation2 of the world, except again in a world with one
     way in: Palaver Point (world 3519) kept players who had no bind point (GitHub #2961).
  4. The **faction's starting zone**.

  A wake at a Holo-Crypt (`BezgelorWorld.Zone.DeathHooks`) in a world with none asks for the same
  place without the bind point (`ctx.wake`), so the player stays in the zone they died in: in a
  world with one way in, at the arrival.

  **A way out of an instance.** In an instance a player may leave (`Instances.Rules.leavable?/1`:
  not a battleground, warplot or tutorial), a player who already stands within
  `instance_exit_radius/0` (15 m) of its start, or is in one with no start, is taken **out of
  the instance** to where they came in (`BezgelorWorld.Instances.exit_instance/2`; kind
  `:instance_exit`, no location: the zone has the player's connection do it). So the start is
  never a trap: a second `/c stuck` there, or the Stuck window's resurrect, leads out (players
  were locked inside the Fragment Zero expedition, whose steps could not be done). `/c leave`
  does the same at once (`BezgelorWorld.Instances.Leave`). The exception is an expedition whose group has
  moved on by a teleport (`BezgelorWorld.Scripts.Shiphand`, "Left behind"): the player who arrives at its
  start is taken to the group, so a second `/c stuck` does not lead out there; `/c leave` does.
  """

  alias BezgelorData.Instances, as: InstanceData
  alias BezgelorWorld.HoloCrypt
  alias BezgelorWorld.Instances.Rules

  @default_wait_ms 10_000
  @default_cooldown_ms 300_000
  @default_tolerance 1.5
  @default_exit_radius 15.0

  # Open worlds with one way in and no start location, and the WorldLocation2 of their arrival: any place inside, the
  # Holo-Crypt too, would leave a stuck player as shut in as before. A player who died there wakes at the Holo-Crypt, or
  # at the arrival, by the way out, where none is known. Palaver Point (3519), whose units no capture has.
  @shut_in_worlds %{3519 => 53_094}

  @type kind :: :resurrection_point | :instance_start | :instance_exit | :bind_point | :zone_entry | :faction_start
  @type reason :: :dead | :already_waiting | :combat | :encounter | :pvp | {:cooldown, pos_integer()}

  defp config, do: Application.get_env(:bezgelor_world, :stuck, [])

  @doc "How long the player must stand still (milliseconds)."
  @spec wait_ms() :: pos_integer()
  def wait_ms, do: Keyword.get(config(), :wait_ms, @default_wait_ms)

  @doc "The wait after a move before `/c stuck` works again (milliseconds)."
  @spec cooldown_ms() :: pos_integer()
  def cooldown_ms, do: Keyword.get(config(), :cooldown_ms, @default_cooldown_ms)

  @doc "How far from where they asked a waiting player may drift before it counts as moving (units)."
  @spec move_tolerance() :: float()
  def move_tolerance, do: Keyword.get(config(), :move_tolerance, @default_tolerance)

  @doc "Within this distance of an instance's start (units), `/c stuck` leads out of the instance."
  @spec instance_exit_radius() :: float()
  def instance_exit_radius, do: Keyword.get(config(), :instance_exit_radius, @default_exit_radius)

  @doc """
  May the player start? `s`: `dead?`, `waiting?`, `in_combat?`, `world_id`, `any_combat?`
  (anyone in the zone instance is in combat), `cooldown_left_ms`. `:ok` or `{:error, reason}`.
  """
  @spec check_start(map()) :: :ok | {:error, reason()}
  def check_start(s) do
    kind = Rules.kind(s[:world_id])

    cond do
      s[:dead?] -> {:error, :dead}
      s[:waiting?] -> {:error, :already_waiting}
      s[:in_combat?] -> {:error, :combat}
      kind == :pvp -> {:error, :pvp}
      kind != :open and s[:any_combat?] -> {:error, :encounter}
      (s[:cooldown_left_ms] || 0) > 0 -> {:error, {:cooldown, s[:cooldown_left_ms]}}
      true -> :ok
    end
  end

  @doc """
  May the Stuck window's resurrect (a death, `BezgelorWorld.Zone.UnstuckHooks`) start, or land?
  It is refused where `/c stuck` is: dead, in combat, in a battleground, or in an instance while
  anyone in it is fighting (owner decision, 2026-12-01: it must not dodge a kill). It has no
  waiting state or cooldown of its own here: the spell has them. `s` as for `check_start/1`.
  """
  @spec check_death(map()) :: :ok | {:error, :dead | :combat | :pvp | :encounter}
  def check_death(s) do
    kind = Rules.kind(s[:world_id])

    cond do
      s[:dead?] -> {:error, :dead}
      s[:in_combat?] -> {:error, :combat}
      kind == :pvp -> {:error, :pvp}
      kind != :open and s[:any_combat?] -> {:error, :encounter}
      true -> :ok
    end
  end

  @doc "Has the player moved away from `from` (both `{x, y, z}`)? Beyond the tolerance only."
  @spec moved?({number(), number(), number()}, {number(), number(), number()}) :: boolean()
  def moved?(from, to), do: distance(from, to) > move_tolerance()

  @doc "Straight-line distance."
  @spec distance({number(), number(), number()}, {number(), number(), number()}) :: float()
  def distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt(:math.pow(ax - bx, 2) + :math.pow(ay - by, 2) + :math.pow(az - bz, 2))

  @doc """
  Where the player goes. `ctx`: `world_id`, `position`, `faction_id`, `bind` (the bind point's
  arrival location or nil; read before the zone is asked, the database is not the zone's to
  call). An optional `checkpoint` replaces the instance start for the player's current objective;
  `wake` (true) is a player who died here and wakes at a Holo-Crypt, not one who is stuck.
  Tests may pass `terminals` (bind points), `starts` (start locations) and `instance`
  (the instance data document or nil) instead of the real data.

  Returns `{:ok, location, kind, label}`; `location` is a teleport location with
  `source: :stuck`, `label` a short place for the player to read. Kind `:instance_exit` has
  `location` nil: the player leaves the instance for its return location, which only the
  player's connection knows (`BezgelorWorld.Instances.exit_instance/2`).
  """
  @spec destination(map()) :: {:ok, map() | nil, kind(), String.t()}
  def destination(ctx) do
    tiers =
      cond do
        Rules.leavable?(ctx.world_id) -> [&far_instance_start_tier/1, &instance_exit_tier/1]
        Rules.instanced?(ctx.world_id) -> [&instance_start_tier/1, &bind_tier/1, &entry_tier/1]
        is_map_key(@shut_in_worlds, ctx.world_id) and not Map.get(ctx, :wake, false) -> [&bind_tier/1, &entry_tier/1]
        true -> [&terminal_tier/1, &bind_tier/1, &entry_tier/1]
      end

    case Enum.find_value(tiers, fn tier -> tier.(ctx) end) ||
           {fallback_start(ctx.faction_id), :faction_start, "the starting area of your faction"} do
      {nil, :instance_exit, label} -> {:ok, nil, :instance_exit, label}
      {location, kind, label} -> {:ok, Map.put(location, :source, :stuck), kind, label}
    end
  end

  # The instance's start, unless the player already stands there: then it is no help.
  defp far_instance_start_tier(ctx) do
    with {location, _, _} = tier <- instance_start_tier(ctx),
         true <- distance(location.position, ctx.position) > instance_exit_radius() do
      tier
    else
      _ -> nil
    end
  end

  defp instance_exit_tier(_ctx), do: {nil, :instance_exit, "where you entered this place"}

  defp instance_start_tier(%{checkpoint: {:ok, location, label}}),
    do: {location, :instance_start, label}

  defp instance_start_tier(ctx) do
    if location = instance_start(ctx), do: {location, :instance_start, "the start of this place"}
  end

  defp terminal_tier(ctx) do
    case HoloCrypt.open_world(Map.put_new(ctx, :faction_id, nil)) do
      {:ok, location, label} -> {location, :resurrection_point, label}
      nil -> nil
    end
  end

  defp bind_tier(ctx), do: if(ctx[:bind], do: {ctx.bind, :bind_point, "your bind point"})

  defp entry_tier(ctx) do
    if entry = zone_entry(ctx), do: {entry.location, entry.kind, entry.label}
  end

  # -- tiers -----------------------------------------------------------------------------

  defp instance_start(ctx) do
    doc = if Map.has_key?(ctx, :instance), do: ctx.instance, else: InstanceData.for_world(ctx.world_id)

    case InstanceData.start(doc) do
      # (a start on a platform that flies off, the Hycrest Insurrection's drop ship: where a dead player wakes instead)
      %{on_platform: platform} when is_integer(platform) ->
        case HoloCrypt.instance(ctx, fn _objective -> false end) do
          {:ok, location, _label} -> location
          nil -> nil
        end

      %{position: position, yaw: yaw} -> %{world_id: ctx.world_id, position: position, rotation: {yaw, 0.0, 0.0}}
      _ -> nil
    end
  end

  defp zone_entry(%{world_id: world_id} = ctx) do
    starts = Map.get_lazy(ctx, :starts, &BezgelorCore.Zone.starts/0)

    case starts
         |> Enum.filter(&(&1.world_id == ctx.world_id))
         |> Enum.min_by(&distance(&1.position, ctx.position), fn -> nil end) do
      nil ->
        case @shut_in_worlds do
          %{^world_id => arrival} -> if ctx[:wake], do: arrival(arrival)
          _ -> first_location(world_id)
        end

      start ->
        %{
          location: Map.take(start, [:world_id, :zone_id, :position, :rotation]),
          kind: :zone_entry,
          label: "the entry of this zone"
        }
    end
  end

  defp arrival(world_location_id) do
    case BezgelorProtocol.Teleport.world_location(world_location_id) do
      {:ok, location} -> %{location: location, kind: :zone_entry, label: "the entry of this zone"}
      :error -> nil
    end
  end

  # The world's first WorldLocation2 (by id), as Instances.fallback_entrance/1 does for a map with no start.
  defp first_location(world_id) do
    case world_id |> BezgelorData.Store.get_world_locations_for_world() |> Enum.sort_by(&Map.get(&1, :ID, Map.get(&1, :id))) do
      [wl | _] ->
        %{
          location: %{world_id: world_id, zone_id: wl.worldZoneId, position: {wl.position0 / 1, wl.position1 / 1, wl.position2 / 1}},
          kind: :zone_entry,
          label: "the entry of this zone"
        }

      [] ->
        nil
    end
  rescue
    _ -> nil
  end

  defp fallback_start(faction_id), do: Map.take(BezgelorCore.Zone.default_spawn(faction_id || 167), [:world_id, :zone_id, :position, :rotation])
end

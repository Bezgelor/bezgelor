defmodule BezgelorWorld.Teleporters do
  @moduledoc """
  The Eldan Teleporters: the pads that carry a player in and out of the Exo-Labs (and the
  pairs of pads like them in the open world). Nothing in NexusForever or the client tables
  moves a player through one: in retail the server did, from a trigger on an invisible
  unit beside the pad ("Increased trigger volume size for teleporters", patch notes), and
  the quests say "step onto the teleporter". `apps/bezgelor_data/priv/data/eldan_teleporters.json`
  (`tools/teleporters/generate.py`) names both ends of each door the data names; this
  module is the pure side of the rule, `BezgelorWorld.Zone.TeleporterHooks` the zone's.

  ## The rule

  A teleporter is a trigger sphere (`radius/0`) around its `from` end that carries the
  player to its `to` end through the ordinary teleport (`BezgelorProtocol.Teleport`), also
  within one world: the Exo-Labs lie under the hillsides of the same world. Every door is
  two teleporters, one each way (`reverse`), except a hand-written pad that leads one way only
  (`one_way` says why: the Star-Comm Station surface pad into The Elder Vault, whose hub pad is
  already another door's inner end). The player lands on top of the far pad (the
  `to` end's `arrival`: the map marker on the pad, or the captured pad unit raised by the
  height of a pad), not at its trigger (`to_pad`, the reverse's `position`): a captured
  pad unit stands at the foot of the pad, and landing on it put the player under the pad.
  Where the unit stands more than `@marker_gap` sideways from the end's marker, the player
  lands on the marker, on the second trigger `marker_triggers/0` puts there: landing above
  Exo-Lab A37's inner unit, 29 m from its marker, put players inside a wall.

  A player who arrives inside the trigger of the pad it left by (the pairs end at each
  other's pad) must not be sent back at once: a teleporter fires on entering its sphere
  from outside, never for a player who is already inside it (arrival, login; the exceptions are a pit,
  `band`, and the Water Temple's portal, `Zone.TeleporterHooks`). It is armed
  again when the player has left the sphere by `rearm_margin/0` more. That per-player
  state is `t:state/0`; `step/3` is a pure function of the data, the position and the state.

  A record can name the prerequisite under which the client draws its pad switched off (`closed_by`): the pad then
  carries nobody who meets it. The pads into the Primary Security Matrix rooms of Farside's Bio-Dome 3 are lit for
  one faction each; the pads out of the rooms carry anyone. Two records on one spot, each closed to the other faction,
  are one pad with a way for each (`for_player/2`): the pad at Spineridge Nest in Southern Grimvault.

  Designed values (docs/design/designed-values.md, "Teleporters"): the radius, the margin,
  and the use of the pairs themselves; the pairs say how they were found (`provenance`,
  `basis`).
  """

  require Logger

  @file_name "eldan_teleporters.json"

  # A pad is a few metres across; the retail trigger was widened at least once. Designed.
  @default_radius 4.0
  @default_rearm_margin 2.0

  # The Eldan Teleporter's effects (client tables, see `BezgelorWorld.Zone.TeleporterHooks`).
  @depart_spell 29_073
  @arrive_spell 29_569
  # Spell4 43116 "Return to Entrance?": its Teleport effect follows its Proxy of 29073 by 500 ms.
  @carry_delay_ms 500

  @type position :: {float(), float(), float()}
  @type t :: %{
          id: String.t(),
          name: String.t(),
          rule: String.t(),
          provenance: String.t(),
          world_id: non_neg_integer(),
          position: position(),
          to: BezgelorProtocol.Teleport.location() | nil,
          to_pad: position() | nil,
          exit: String.t() | nil,
          reverse: String.t() | nil,
          one_way: String.t() | nil,
          quests: [non_neg_integer()]
        }
  @typedoc "The ids of the teleporters a player is standing in (or arrived in) and may not fire."
  @type state :: MapSet.t(String.t())

  @doc "The trigger radius around a pad (units); `config :bezgelor_world, :teleporter_radius`."
  @spec radius() :: float()
  def radius, do: Application.get_env(:bezgelor_world, :teleporter_radius, @default_radius) / 1

  @doc "How far beyond the radius a player must go before the pad fires for it again."
  @spec rearm_margin() :: float()
  def rearm_margin,
    do: Application.get_env(:bezgelor_world, :teleporter_rearm_margin, @default_rearm_margin) / 1

  @doc """
  The effect on a player stepping onto a pad: Spell4 29073 "Exo-Lab - Teleport Out - Fluff
  Spell" (the Eldan Teleporter's skin and beam, Spell4Visual group 4185; holds the player for
  1650 ms). `config :bezgelor_world, :teleporter_depart_spell`.
  """
  @spec depart_spell() :: non_neg_integer()
  def depart_spell,
    do: Application.get_env(:bezgelor_world, :teleporter_depart_spell, @depart_spell)

  @doc """
  The effect on a player landing on the far pad: Spell4 29569 "Exo-Lab - Teleport In - Fluff
  Spell" (the re-entry effect, Spell4Visual group 4358). `config :bezgelor_world, :teleporter_arrive_spell`.
  """
  @spec arrive_spell() :: non_neg_integer()
  def arrive_spell,
    do: Application.get_env(:bezgelor_world, :teleporter_arrive_spell, @arrive_spell)

  @doc """
  How long the departure effect plays before the teleport (ms): the 500 ms between Spell4 43116's
  Proxy of 29073 and its Teleport effect. `config :bezgelor_world, :teleporter_carry_delay_ms`.
  """
  @spec carry_delay_ms() :: non_neg_integer()
  def carry_delay_ms,
    do: Application.get_env(:bezgelor_world, :teleporter_carry_delay_ms, @carry_delay_ms)

  @doc """
  The triggers whose `from` end is in `world_id`: every teleporter, and for each door whose map
  marker (`from_marker`) stands more than `@marker_gap` from the trigger's own position a second
  trigger on the marker (`marker_triggers/0`).
  """
  @spec for_world(non_neg_integer()) :: [t()]
  def for_world(world_id) do
    Enum.reject(
      Map.get(all(), world_id, []) ++ Map.get(marker_triggers(), world_id, []),
      &switched_off?/1
    )
  end

  # Pads off unless configured: none. (The whirlwind down from Bride Vultura's nest, `cr25652-nest:down`, was
  # here until its landing was found in the client: Spell4 36442 "Q5515 - Teleport to Ground", issue 510.)
  @default_off []

  @doc """
  Is this teleporter switched off on its own? `config :bezgelor_world, :teleporters_off, [id]` lists
  the ids of the pads to leave out; a door's marker trigger (`<id>@marker`) goes with it. Default:
  #{inspect(@default_off)}: every pad on.
  """
  @spec switched_off?(t()) :: boolean()
  def switched_off?(%{id: id}) do
    case Application.get_env(:bezgelor_world, :teleporters_off, @default_off) do
      [] -> false
      off -> String.replace_suffix(id, "@marker", "") in off
    end
  end

  # The trigger of a door found by a quest direction is the captured invisible unit within 30 m of
  # the quest's map marker (`tools/teleporters/generate.py`, SNAP_RANGE), and the unit can stand
  # across the pad from the marker: Exo-Lab 78's is 14 m off (report 136: a player stood on the
  # marker, 1.3 m from it, and nothing happened), Exo-Lab 79's 17 m, Exo-Lab A37's 20 to 29 m. The
  # quest and the client's map send the player to the marker, so a door whose marker is further
  # from its trigger than the sphere has a second trigger there, with the same destination. Designed.
  @marker_gap 6.0

  @doc """
  The extra triggers on the map markers of the doors whose marker lies more than `@marker_gap`
  sideways from the door's own trigger: `%{world_id => [t]}`, ids `"<door id>@marker"`, the door's
  destination. They are triggers only: `all/0` (the pairs) does not list them.
  """
  @spec marker_triggers() :: %{non_neg_integer() => [t()]}
  def marker_triggers do
    case :persistent_term.get({__MODULE__, :markers}, nil) do
      nil ->
        found = build_marker_triggers(all())
        :persistent_term.put({__MODULE__, :markers}, found)
        found

      found ->
        found
    end
  end

  @doc false
  def build_marker_triggers(by_world) do
    by_world
    |> Map.values()
    |> List.flatten()
    |> Enum.flat_map(&marker_trigger/1)
    |> Enum.group_by(& &1.world_id)
  end

  defp marker_trigger(%{from_marker: marker} = t) when is_integer(marker) and marker > 0 do
    with {:ok, wl} <- BezgelorData.Store.get(:world_locations, marker),
         true <- wl.worldId == t.world_id,
         pos = {wl.position0 * 1.0, wl.position1 * 1.0, wl.position2 * 1.0},
         true <- horizontal(pos, t.position) > @marker_gap do
      [%{t | id: t.id <> "@marker", name: t.name <> " (map marker)", position: pos}]
    else
      _ -> []
    end
  end

  defp marker_trigger(_), do: []

  defp horizontal({x1, _, z1}, {x2, _, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (z1 - z2) * (z1 - z2))

  @doc """
  Is this pad held off? A record the data marks `default_off` (a hand-written pad whose landing waits for the
  owner; none today: the Squirg Cave pair was, until the captured eggs round its landing showed the tunnel's floor
  there, #2078) is off unless
  `config :bezgelor_world, :teleporters_on, [id]` names it; a door's marker trigger (`<id>@marker`) goes with it.
  Every other pad is never held off here. The switch reads only `teleporters_on`, so turning these on changes no
  other pad.
  """
  @spec held_off?(t()) :: boolean()
  def held_off?(%{default_off: true, id: id}),
    do: String.replace_suffix(id, "@marker", "") not in Application.get_env(:bezgelor_world, :teleporters_on, [])

  def held_off?(_teleporter), do: false

  @doc "The triggers of `world_id` that can fire: `for_world/1` without the pads held off (`held_off?/1`)."
  @spec live(non_neg_integer()) :: [t()]
  def live(world_id), do: world_id |> for_world() |> Enum.reject(&held_off?/1)

  @doc """
  `pads` in the order to try them for one player: those that carry them (`carries?`) first, so that of two on one spot
  the player's own fires (`step/4` fires one). Only a pad with a `closed_by` is asked about.
  """
  @spec for_player([t()], (t() -> boolean())) :: [t()]
  def for_player(pads, carries?) do
    {open, closed} = Enum.split_with(pads, &(Map.get(&1, :closed_by) == nil or carries?.(&1)))
    open ++ closed
  end

  @doc "Every teleporter: `%{world_id => [t]}`."
  @spec all() :: %{non_neg_integer() => [t()]}
  def all do
    case :persistent_term.get({__MODULE__, :all}, nil) do
      nil ->
        loaded = load()
        :persistent_term.put({__MODULE__, :all}, loaded)
        loaded

      loaded ->
        loaded
    end
  end

  @doc "Every teleporter, by world and name (the admin portal's list)."
  @spec list() :: [t()]
  def list,
    do: all() |> Map.values() |> List.flatten() |> Enum.sort_by(&{&1.world_id, &1.name, &1.id})

  @doc "The teleporter with this id, or nil."
  @spec get(String.t()) :: t() | nil
  def get(id), do: all() |> Map.values() |> List.flatten() |> Enum.find(&(&1.id == id))

  @doc "The teleporters serving quest `quest_id` (the data says which quests point at a door)."
  @spec for_quest(non_neg_integer()) :: [t()]
  def for_quest(quest_id),
    do: all() |> Map.values() |> List.flatten() |> Enum.filter(&(quest_id in &1.quests))

  @doc """
  Where a quest marker (WorldLocation2) that is the door of a teleporter leads: the marker of the pad inside, or
  the marker itself when it is not a door (or the data has no marker for the far end). "Enter Exo-Lab 78 using
  the Eldan Teleporter" (`Quest.Info`, an EnterArea placed by its QuestDirection) is done inside the lab, not at
  the door.
  """
  @spec beyond(non_neg_integer()) :: non_neg_integer()
  def beyond(marker) do
    case Enum.find(
           all() |> Map.values() |> List.flatten(),
           &(&1.from_marker == marker and &1.rule == "quest_direction" and
               String.ends_with?(&1.id, ":in"))
         ) do
      %{to_marker: to} when is_integer(to) -> to
      _ -> marker
    end
  end

  @doc """
  The teleporters whose sphere holds `position`. A trigger's sphere is its own `:radius` when it
  has one (`BezgelorWorld.Zone.PortalPads` sizes each pad), else `radius` (`radius/0` by default).
  """
  @spec inside([t()], position(), float()) :: [t()]
  def inside(teleporters, position, radius \\ radius()) do
    Enum.filter(teleporters, fn t ->
      r = trigger_radius(t, radius)
      distance2(t, position) <= r * r
    end)
  end

  defp trigger_radius(t, default), do: (Map.get(t, :radius) || default) / 1

  # How far beyond its radius a player still counts as near a pad (the near-miss log).
  @near_margin 4.0

  @doc "How far beyond its radius a player still counts as near a trigger (`near/3`)."
  @spec near_margin() :: float()
  def near_margin, do: @near_margin

  @doc """
  Is any trigger of world `world_id` within its sphere's radius plus `margin` of `position`,
  sideways? Every trigger of the world counts, switched off or held off or not, and height is
  left out, so with none a step meets no trigger of `live/1`: it stands in none (`inside/3`) and is
  near none within `margin` (`near/3`, with `near_margin/0`). A cheap test made before them.
  """
  @spec any_within?(non_neg_integer(), position(), float(), float()) :: boolean()
  def any_within?(world_id, {x, _, z}, margin, radius \\ radius()) do
    within? = fn %{position: {tx, _, tz}} = t ->
      r = trigger_radius(t, radius) + margin
      (tx - x) * (tx - x) + (tz - z) * (tz - z) <= r * r
    end

    Enum.any?(Map.get(all(), world_id, []), within?) or
      Enum.any?(Map.get(marker_triggers(), world_id, []), within?)
  end

  @doc """
  The teleporters `position` is near without being inside: `{t, distance}` for each whose sphere
  it misses by at most #{@near_margin} units sideways (within the standing band), `distance` its
  sideways distance from the trigger. For the near-miss log (`BezgelorWorld.Zone.TeleporterHooks`).
  """
  @spec near([t()], position(), float()) :: [{t(), float()}]
  def near(teleporters, position, radius \\ radius()) do
    for t <- teleporters,
        r = trigger_radius(t, radius),
        d2 = distance2(t, position),
        d2 != :infinity and d2 > r * r and d2 <= (r + @near_margin) * (r + @near_margin),
        do: {t, :math.sqrt(d2)}
  end

  @doc """
  One position update of a player: `{fired, state}`, `fired` the teleporter to use or nil.

  `state` is nil for a player not seen yet: whatever it stands in is then disarmed and nothing
  fires (it has just arrived, or logged in on a pad), but for a trigger with a `band`: nobody arrives in a pit, and
  who logs in there has no other way out.

  Anything with an `id` and a `position` is a trigger here, and `radius` (`radius/0` by
  default) the size of its sphere: `BezgelorWorld.Zone.PortalPads` uses the rule for the
  instance portals a player walks into.
  """
  @spec step([t()], position(), state() | nil, float()) :: {t() | nil, state()}
  def step(teleporters, position, state, radius \\ radius())

  def step(teleporters, position, nil, radius) do
    inside = inside(teleporters, position, radius)
    {Enum.find(inside, &Map.get(&1, :band)), MapSet.new(inside, & &1.id)}
  end

  def step(teleporters, position, %MapSet{} = disarmed, radius) do
    inside = inside(teleporters, position, radius)
    inside_ids = MapSet.new(inside, & &1.id)

    # still disarmed: inside the rearm sphere (each trigger's radius plus the margin)
    still =
      Enum.reduce(teleporters, MapSet.new(), fn t, acc ->
        keep = trigger_radius(t, radius) + rearm_margin()

        if MapSet.member?(disarmed, t.id) and distance2(t, position) <= keep * keep,
          do: MapSet.put(acc, t.id),
          else: acc
      end)

    case Enum.find(inside, &(not MapSet.member?(still, &1.id))) do
      nil -> {nil, still}
      t -> {t, MapSet.union(still, inside_ids)}
    end
  end

  @doc "The teleport location of `t`'s destination."
  @spec destination(t()) :: BezgelorProtocol.Teleport.location() | nil
  def destination(%{to: to}), do: to

  @doc "Does this pad leave an instance (`exit: \"instance\"`) rather than carry the player to a fixed place?"
  @spec instance_exit?(t()) :: boolean()
  def instance_exit?(%{exit: "instance"}), do: true
  def instance_exit?(_teleporter), do: false

  @doc false
  def parse(%{"teleporters" => list}) when is_list(list) do
    list
    |> Enum.map(&entry/1)
    |> Enum.group_by(& &1.world_id)
  end

  def parse(_), do: %{}

  defp entry(%{"exit" => "instance"} = e) do
    from = e["from"]

    %{
      id: e["id"],
      name: e["name"],
      rule: e["rule"],
      provenance: e["provenance"],
      world_id: from["world_id"],
      position: to_position(from["position"]),
      # An exit out of an instance: no fixed destination (`Instances.exit_instance/2` takes the player
      # to the location saved at entry). `to` and `to_pad` are nil.
      to: nil,
      to_pad: nil,
      exit: "instance",
      reverse: nil,
      one_way: e["one_way"],
      quests: e["quests"] || [],
      from_marker: e["from_marker"],
      to_marker: nil,
      basis: e["basis"],
      radius: e["radius"],
      default_off: e["default_off"] == true
    }
  end

  defp entry(e) do
    from = e["from"]
    to = e["to"]

    %{
      id: e["id"],
      name: e["name"],
      rule: e["rule"],
      provenance: e["provenance"],
      world_id: from["world_id"],
      position: to_position(from["position"]),
      to: to |> location() |> designed_arrival(e["designed_arrival"]) |> cut(e["cut"]),
      to_pad: to_position(to["position"]),
      exit: nil,
      reverse: e["reverse"],
      one_way: e["one_way"],
      quests: e["quests"] || [],
      from_marker: e["from_marker"],
      to_marker: e["to_marker"],
      basis: e["basis"],
      # A pad that names its own size (`tools/teleporters/generate.py`: the Water Temple's, from its display);
      # nil takes `radius/0`.
      radius: e["radius"],
      band: e["band"],
      # No effects of the Eldan Teleporter on the player, on leaving or on arriving (the Water Temple's lake door).
      plain: e["plain"] == true,
      # The prerequisite under which the client draws the pad unit switched off (`Zone.TeleporterHooks`).
      closed_by: e["closed_by"],
      # A hand-written pad held off until the operator names it (`held_off?/1`).
      default_off: e["default_off"] == true
    }
  end

  # A pad whose way is a cut from one place to the other (`"cut": true`, from a recording): no loading picture.
  defp cut(location, true), do: Map.merge(location, %{loading_screen: false, turn_camera: true})
  defp cut(location, _), do: location

  # The teleport lands on the destination pad's top (`arrival`), not at its trigger: a captured pad unit
  # stands at the foot of its pad, and landing there put the player under the pad (report 45).
  defp location(l) do
    base = %{
      world_id: l["world_id"],
      position: to_position(l["arrival"] || l["position"]),
      rotation: to_rotation(l["rotation"])
    }

    # The WorldZone of the end is information (`world_zone`), not part of the teleport: the session's zone
    # stays what it was until the client reports the zone it entered (ClientZoneChange), which is what
    # credits EnterZone objectives; a zone set here would make that report look like no change.
    case l["zone_id"] do
      z when is_integer(z) and z > 0 -> Map.put(base, :world_zone, z)
      _ -> base
    end
  end

  # A captured arrival under the floor a player stands on is replaced by the record's designed one (generate.py
  # `DESIGNED_ARRIVALS`). A record's `designed_arrival` is where the player lands. Designed
  # (docs/design/designed-values.md, "Teleporters").
  defp designed_arrival(loc, %{"position" => [x, y, z]}),
    do: %{loc | position: {x * 1.0, y * 1.0, z * 1.0}}

  defp designed_arrival(loc, _), do: loc

  defp to_position([x, y, z]), do: {x * 1.0, y * 1.0, z * 1.0}
  defp to_rotation([x, y, z]), do: {x * 1.0, y * 1.0, z * 1.0}
  defp to_rotation(_), do: nil

  # The trigger is horizontal proximity within a vertical standing band: a
  # pad's captured position is at the prop's base, 4-5 units below where a
  # character stands on it (the Exo-Lab 71 pad: from -942.26, its marker
  # -937.60), so a plain 3D distance misses a player standing dead-center
  # on the pad (bez-s40). The band keeps a player on the hillside ABOVE a
  # lab's inner pad (60+ units up, "the labs lie under the hillside") from
  # dropping in - "Increased trigger volume size for teleporters" (Carbine
  # patch notes) says retail fought the same thing.
  @standing_band 8.0

  # A record may name a taller one (`band`): the pit under a platform, which a falling player has to meet on the way
  # down whatever the time between two reports of its place.
  defp distance2(%{position: {x1, y1, z1}} = t, {x2, y2, z2}) do
    if abs(y1 - y2) > (Map.get(t, :band) || @standing_band),
      do: :infinity,
      else:
        (
          dx = x1 - x2
          dz = z1 - z2
          dx * dx + dz * dz
        )
  end

  defp load do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> @file_name)

    with {:ok, body} <- File.read(path),
         {:ok, json} <- Jason.decode(body) do
      loaded = parse(json)

      Logger.info(
        "[Teleporter] #{Enum.sum(for {_, l} <- loaded, do: length(l))} teleporters in #{map_size(loaded)} worlds"
      )

      loaded
    else
      error ->
        Logger.warning("[Teleporter] No teleporters (#{path}): #{inspect(error)}")
        %{}
    end
  end
end

defmodule BezgelorWorld.Script.Commands do
  @moduledoc """
  The `/c script` GM commands (NF `ScriptCommandCategory`: `reload`, `info`), with
  testing aids for scripted content:

    * `/c script list` - the scripts loaded in your zone instance
    * `/c script errors` - its recent script errors
    * `/c script reload` - reload changed script modules and the encounter data
      (`BezgelorWorld.Script.Registry.reload/0`)
    * `/c script signal <name> [boss]` - send `on_signal(name)` to your zone's map
      scripts (world bosses: `summon`, `spawn_now`, `despawn`; where a world has
      several, `[boss]` is the slug of one, otherwise the nearest hears it)
    * `/c script cinematic <name>` - play a cinematic to yourself
      (#{Enum.join(~w(northern_wilds everstar crimson levian tutorial), ", ")})
    * `/c script damage <percent>` - your target loses that share of its
      maximum health, dealt by you (health phases, kill credit)
    * `/c script interrupt` - your target's cast stops as if an interrupt got through its armor (a
      Protogames boss drops its shield, Moment of Opportunity)
    * `/c script aura [off] <spell id>` - a spell's aura on yourself, as a script's `aura`/`unaura` puts it on (to try
      a scene's buff before writing it into a stage)
    * `/c script where` - your position as the server has it
    * `/c script mark [label]` - note where you stand and how you face in a list of the world (`marks` shows
      it, `mark clear` empties it); for sending many positions at once (`mark/3`)
    * `/c script marks show [creature id]` - a creature (your target's kind, unless one is named) stands on each
      mark of the world, facing as it was marked, in your zone; `marks hide` takes them away
    * `/c scene <words>` - play, stop, wind and change a staged scene of your zone (`scene/3`)
    * `/c place <words>` - put your target (a console, a button, a prop) somewhere and note where (`place/3`)

  Each returns the reply text. Logged `[Script] GM ...`.
  """

  require Logger

  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Zone.Instance

  @cinematics %{
    "northern_wilds" => BezgelorWorld.Cinematic.NorthernWildsOnCreate,
    "everstar" => BezgelorWorld.Cinematic.EverstarGroveOnCreate,
    "crimson" => BezgelorWorld.Cinematic.CrimsonIsleOnCreate,
    "crimson_shield" => BezgelorWorld.Cinematic.CrimsonIsleShieldGenerator,
    "crimson_invasion" => BezgelorWorld.Cinematic.CrimsonIsleDominionInvasion,
    "crimson_annihilator" => BezgelorWorld.Cinematic.CrimsonIsleEldanAnnihilator,
    "levian" => BezgelorWorld.Cinematic.LevianBayOnCreate,
    "levian_starcomm" => BezgelorWorld.Cinematic.LevianBayStarCommStation,
    "levian_elder_cube" => BezgelorWorld.Cinematic.LevianBayElderCube,
    "levian_escape" => BezgelorWorld.Cinematic.LevianBayEscape,
    "infestation_arrival" => BezgelorWorld.Cinematic.InfestationArrival,
    "infestation_departure" => BezgelorWorld.Cinematic.InfestationDeparture,
    "widowmaker_escape" => BezgelorWorld.Cinematic.CrashedShipEscape.Widowmaker,
    "azrion_escape" => BezgelorWorld.Cinematic.CrashedShipEscape.FistOfAzrion,
    "big_baby" => BezgelorWorld.Cinematic.DepartmentWeapon.BigBaby,
    "x_periment" => BezgelorWorld.Cinematic.DepartmentWeapon.XPeriment,
    "lopp_wedding" => BezgelorWorld.Cinematic.LoppWedding,
    "m13_arrival" => BezgelorWorld.Cinematic.OutpostM13Arrival,
    "m13_departure" => BezgelorWorld.Cinematic.OutpostM13Departure,
    "tutorial" => BezgelorWorld.Cinematic.NoviceTutorialOnEnter
  }

  @usage "Usage: /c script list | errors | reload | signal <name> [boss] | cinematic <" <>
           Enum.join(Map.keys(@cinematics) |> Enum.sort(), "|") <> "> | damage <percent> | interrupt | aura [off] <spell id> | where | mark [label] | marks [show [creature id] | hide] | mark clear"

  @doc "Cinematic names for `/c script cinematic` (and the portal)."
  def cinematics, do: @cinematics

  @doc "Run a `/c script` command for the player `guid` in zone `zone`; returns the reply."
  @spec run([String.t()], {non_neg_integer(), non_neg_integer()} | nil, non_neg_integer() | nil) ::
          String.t()
  def run(args, zone, guid)

  def run(["reload"], _zone, _guid) do
    result = Registry.reload()
    Logger.info("[Script] GM reload: #{inspect(result)}")

    "Scripts reloaded: #{length(result.reloaded)} modules, #{result.bindings} bindings, #{result.zones} zones told" <>
      if(result.skipped == [], do: ".", else: "; skipped #{inspect(result.skipped)}.")
  end

  def run(_args, nil, _guid), do: "You are not in a zone."

  def run(["list"], zone, _guid) do
    case Instance.scripts(zone, :list) do
      [] ->
        "No scripts in this zone."

      list ->
        "Scripts: " <>
          Enum.map_join(list, ", ", &"#{&1.name} (#{&1.type}#{if &1.disabled, do: ", disabled"})")
    end
  end

  def run(["errors"], zone, _guid) do
    case Instance.scripts(zone, :errors) do
      [] ->
        "No script errors in this zone."

      errors ->
        errors
        |> Enum.take(3)
        |> Enum.map_join(
          " | ",
          &"#{&1.name} #{inspect(&1.hook)}: #{String.slice(&1.message, 0, 120)}"
        )
    end
  end

  def run(["signal", name], zone, guid), do: signal(name, nil, zone, guid)
  def run(["signal", name, boss], zone, guid), do: signal(name, boss, zone, guid)

  def run(["cinematic", name], zone, guid) do
    case Map.fetch(@cinematics, name) do
      {:ok, module} ->
        :ok = Instance.scripts(zone, {:cinematic, guid, module})
        "Playing #{module.name()}."

      :error ->
        @usage
    end
  end

  def run(["interrupt"], zone, guid) do
    case Instance.scripts(zone, {:interrupt_target, guid}) do
      :ok -> "Your target's cast was interrupted (GM)."
      {:error, :not_casting} -> "Your target is not casting anything right now."
      {:error, :no_target} -> "Target a creature first."
    end
  end

  def run(["damage", pct], zone, guid) do
    case Float.parse(pct) do
      {p, ""} when p > 0 and p <= 100 ->
        case Instance.scripts(zone, {:damage_target, guid, p}) do
          {:ok, left, lost} -> "Your target took #{lost}% of its health (#{left} left)."
          {:error, :no_target} -> "Target a creature first."
          {:error, reason} -> refusal_text(reason)
        end

      _ ->
        @usage
    end
  end

  # A spell's aura on yourself, as a script would put it on (`aura` / `unaura` of the stage data): to try a scene's
  # buff before writing it into a stage.
  def run(["aura", "off", id], zone, guid), do: gm_aura(id, :off, zone, guid)
  def run(["aura", id], zone, guid), do: gm_aura(id, :on, zone, guid)

  # Where the server has the player (for placing script positions: a launcher, a landing point).
  def run(["where"], zone, guid) do
    case Instance.get_entity(zone, guid) do
      {:ok, %{position: {x, y, z}}} ->
        {world, instance} = zone
        "You are at #{Float.round(x / 1, 2)}, #{Float.round(y / 1, 2)}, #{Float.round(z / 1, 2)} (world #{world}, instance #{instance})."

      _ ->
        "No position for you in this zone."
    end
  end

  def run(["marks"], zone, _guid) do
    case marks(zone) do
      [] -> "No marks in this world yet."
      marks -> "#{length(marks)} marks: " <> Enum.map_join(marks, " | ", &"#{&1["label"]}: #{Enum.join(&1["at"], ", ")}")
    end
  end

  def run(["marks", "show" | creature], zone, guid) when length(creature) <= 1 do
    id = with [text] <- creature, {id, ""} <- Integer.parse(text), do: id, else: (_ -> nil)
    places = for %{"at" => [x, y, z]} = mark <- marks(zone), do: {{x / 1, y / 1, z / 1}, (mark["yaw"] || 0.0) / 1}

    cond do
      creature != [] and id == nil -> @usage
      places == [] -> "No marks in this world yet."
      true ->
        case Instance.scripts(zone, {:marks_show, guid, id, places}) do
          {:ok, count} -> "Showing #{count} of #{length(places)} marks (/c script marks hide takes them away)."
          _ -> "Target a creature to stand on the marks, or name one: /c script marks show <creature id>."
        end
    end
  end

  def run(["marks", "hide"], zone, _guid) do
    {:ok, count} = Instance.scripts(zone, :marks_hide)
    "#{count} shown marks taken away."
  end

  def run(["mark", "clear"], zone, _guid) do
    Instance.scripts(zone, :marks_hide)
    File.rm(marks_path(zone))
    "The list of marks is empty."
  end

  def run(["mark" | label], zone, guid), do: mark(Enum.join(label, " "), zone, guid)

  def run(_args, _zone, _guid), do: @usage

  @doc "What to tell a GM whose damage a target refused (`Zone.Creatures.refusal/1`)."
  @spec refusal_text(atom()) :: String.t()
  def refusal_text(:invulnerable), do: "Your target is invulnerable right now, nothing happened."
  def refusal_text(:evading), do: "Your target is evading right now, nothing happened."
  def refusal_text(:creature_dead), do: "Your target is already dead."
  def refusal_text(other), do: "Your target took no damage: #{inspect(other)}."

  # `/c script mark [label]`: where the GM stands and how they face goes to the end of the world's list of marks,
  # `.tmp/places/marks-world-<id>.json` beside the placed units (`places_path/1`): `label` (the words given, else
  # the mark's number), `at` ([x, y, z], as a script's place has it), `yaw` (radians, as a spawn takes it) and
  # `yaw_degrees`. A macro of the client with the command on a key marks a spot with one press.
  defp mark(label, zone, guid) do
    case Instance.get_entity(zone, guid) do
      {:ok, %{position: {x, y, z}} = me} ->
        marks = marks(zone)
        yaw = elem(Map.get(me, :rotation) || {0.0, 0.0, 0.0}, 0) / 1
        at = Enum.map([x, y, z], &Float.round(&1 / 1, 2))
        label = if label == "", do: to_string(length(marks) + 1), else: label

        entry = %{
          "label" => label,
          "at" => at,
          "yaw" => Float.round(yaw, 3),
          "yaw_degrees" => Float.round(:math.fmod(yaw * 180 / :math.pi() + 360, 360), 1)
        }

        File.write(marks_path(zone), Jason.encode!(marks ++ [entry], pretty: true))
        "Mark #{label} (#{length(marks) + 1}) at #{Enum.join(at, ", ")}, yaw #{entry["yaw_degrees"]}."

      _ ->
        "No position for you in this zone."
    end
  end

  defp marks(zone) do
    with {:ok, text} <- File.read(marks_path(zone)), {:ok, marks} when is_list(marks) <- Jason.decode(text), do: marks, else: (_ -> [])
  end

  defp marks_path(zone), do: Path.join(Path.dirname(places_path(zone)), "marks-" <> Path.basename(places_path(zone)))

  @doc """
  `/c scene <words>`: the words go to the zone's map scripts as the signal `"scene"` (`%{args: words}`, with the
  GM and where they stand), for a script that stages a scene to be played, stopped, wound and changed while a
  tester watches (`BezgelorWorld.Script.ScenePlayer`; Protogames Academy's welcome answers). The script answers in
  the GM's chat.
  """
  @spec scene([String.t()], {non_neg_integer(), non_neg_integer()} | nil, non_neg_integer() | nil) :: String.t() | nil
  def scene(_args, nil, _guid), do: "You are not in a zone."

  def scene(args, zone, guid) do
    position =
      case Instance.get_entity(zone, guid) do
        {:ok, %{position: position}} -> position
        _ -> nil
      end

    :ok = Instance.scripts(zone, {:signal_maps, "scene", %{gm: guid, position: position, args: args}})
    # (the add-on's commands, `ui` first, are answered by the script alone)
    if match?(["ui" | _], args), do: nil, else: "/c scene #{Enum.join(args, " ")}"
  end

  @place_usage "Usage: /c place show | here | set <x> <y> <z> [yaw] | nudge <x|y|z|yaw|pitch|roll> <by> | state <n> | near [metres] | pick [unit] | list | forget (yaw in degrees)"

  @doc """
  `/c place <words>`: the GM's target (a creature of the zone: a console, a button, a prop) is put somewhere while
  they watch, and where it was put is noted for the instance's data. `show`; `here` (where the GM stands, facing as
  they face); `set <x> <y> <z> [yaw]`; `nudge <x|y|z|yaw|pitch|roll> <by>` (metres, degrees; pitch and roll tip the unit, which
  keeps them through the other words); `state <n>` (sends the unit's StandState to everyone who sees it, moves nothing:
  which look a number gives); `list` (what was placed in this
  world); `forget` (empties that list). A unit the client cannot select (a ring on the ground, an invisible unit) is
  picked from a list: `near [metres]` (the zone's creatures around the GM, nearest first, 30 m unless told; with `ui`
  one line, `[place:near] ` and then `<guid> <creature id> <x> <y> <z> <metres> <name>` for each of the nearest twelve, separated by ` | `), and
  `pick <guid>` makes that unit the one the other words move, in place of the target, until `pick` without a unit. Every placing is written to `.tmp/places/world-<id>.json` of the checkout
  the server runs from (the system's temporary directory otherwise), one entry per unit. With `ui` first the answer
  is one `[place:unit] <guid> <creature id> <x> <y> <z> <yaw>` line (or `[place:msg] <text>`) for the add-on.
  The placing lasts as long as the unit: the data file is changed by hand from the list.
  """
  @spec place([String.t()], {non_neg_integer(), non_neg_integer()} | nil, non_neg_integer() | nil) :: String.t()
  def place(_args, nil, _guid), do: "You are not in a zone."
  def place(["ui" | args], zone, guid), do: place_line(place_op(args, zone, guid), zone, true)
  def place(args, zone, guid), do: place_line(place_op(args, zone, guid), zone, false)

  defp place_op(args, zone, guid) do
    number = fn text ->
      case Float.parse(text) do
        {n, ""} -> n
        _ -> nil
      end
    end

    op =
      case args do
        ["show"] ->
          :show

        ["here"] ->
          case Instance.get_entity(zone, guid) do
            {:ok, %{position: position} = me} -> {:to, position, elem(Map.get(me, :rotation) || {0.0, 0.0, 0.0}, 0)}
            _ -> nil
          end

        ["set", x, y, z | yaw] when length(yaw) <= 1 ->
          with [x, y, z] when is_float(x) and is_float(y) and is_float(z) <- Enum.map([x, y, z], number),
               yaw when yaw == [] or is_float(hd(yaw)) <- Enum.map(yaw, number) do
            {:to, {x, y, z}, with([degrees] <- yaw, do: degrees * :math.pi() / 180, else: (_ -> nil))}
          else
            _ -> nil
          end

        ["nudge", axis, by] when axis in ~w(x y z yaw pitch roll) ->
          case number.(by) do
            nil -> nil
            by when axis in ~w(yaw pitch roll) -> {:nudge, String.to_existing_atom(axis), by * :math.pi() / 180}
            by -> {:nudge, String.to_existing_atom(axis), by}
          end

        # (its StandState, for every viewer: which look a state number gives, a hull breach's sealed one)
        ["state", n] ->
          case Integer.parse(n) do
            {n, ""} when n >= 0 and n < 256 -> {:stand_state, n}
            _ -> nil
          end

        [word] when word in ~w(list forget) ->
          String.to_existing_atom(word)

        ["near" | radius] when length(radius) <= 1 ->
          case Enum.map(radius, number) do
            [] -> {:near, 30.0}
            [r] when is_float(r) and r > 0 -> {:near, r}
            _ -> nil
          end

        ["pick"] ->
          {:pick, nil}

        ["pick", unit] ->
          case Integer.parse(unit) do
            {unit, ""} -> {:pick, unit}
            _ -> nil
          end

        _ ->
          nil
      end

    case op do
      nil -> {:text, @place_usage}
      :list -> {:text, placed_text(zone)}
      :forget -> File.rm(places_path(zone)) && {:text, "The list of placed units is empty."}
      {:near, radius} -> {:near, Instance.scripts(zone, {:place_near, guid, radius})}
      # (the pick is the GM's own, kept by their connection, for the zone they are in)
      {:pick, nil} ->
        Process.delete({:place_pick, zone})
        {:text, "Placing your target again."}

      {:pick, unit} ->
        Process.put({:place_pick, zone}, unit)
        {:show, Instance.scripts(zone, {:place_target, guid, :show, unit})}

      op -> {op, Instance.scripts(zone, {:place_target, guid, op, Process.get({:place_pick, zone})})}
    end
  end

  defp place_line({:near, {:ok, units}}, _zone, ui) do
    line = fn %{guid: guid, creature_id: id, position: {x, y, z}, distance: d} ->
      name = BezgelorWorld.BugReport.Context.creature_name(id) || "?"
      [x, y, z, d] = Enum.map([x, y, z, d], &Float.round(&1 / 1, 1))
      if ui, do: "#{guid} #{id} #{x} #{y} #{z} #{d} #{name}", else: "#{guid}: #{name} (#{id}), #{d} m"
    end

    cond do
      # (the add-on's list has twelve rows, and a chat line is short)
      ui -> "[place:near] " <> (units |> Enum.take(12) |> Enum.map_join(" | ", line))
      units == [] -> "No creatures that near."
      true -> Enum.map_join(units, " | ", line)
    end
  end

  defp place_line({:near, _}, _zone, ui), do: if(ui, do: "[place:msg] You are not in the zone.", else: "You are not in the zone.")

  defp place_line({:text, text}, _zone, ui), do: if(ui, do: "[place:msg] " <> text, else: text)
  defp place_line({_op, {:error, _}}, _zone, ui), do: if(ui, do: "[place:msg] Target a unit first.", else: "Target a creature first.")

  defp place_line({op, {:ok, %{guid: guid, creature_id: id, position: {x, y, z}, yaw: yaw} = placed}}, zone, ui) do
    degrees = Float.round(:math.fmod(yaw * 180 / :math.pi() + 360, 360), 1)
    # (pitch and roll in degrees, -180..180, as a script's spawn takes them in radians)
    tilt = fn angle -> Float.round(:math.atan2(:math.sin(angle), :math.cos(angle)) * 180 / :math.pi(), 1) end
    {pitch, roll} = {tilt.(Map.get(placed, :pitch, 0.0)), tilt.(Map.get(placed, :roll, 0.0))}
    entry = %{"creature_id" => id, "position" => Enum.map([x, y, z], &Float.round(&1 / 1, 2)), "yaw" => degrees}
    entry = if pitch != 0.0 or roll != 0.0, do: Map.merge(entry, %{"pitch" => pitch, "roll" => roll}), else: entry
    if op != :show and not match?({:stand_state, _}, op), do: note_placed(zone, guid, entry)
    [x, y, z] = entry["position"]
    tipped = if pitch != 0.0 or roll != 0.0, do: ", pitch #{pitch}, roll #{roll}", else: ""

    if ui,
      do: "[place:unit] #{guid} #{id} #{x} #{y} #{z} #{degrees}",
      else: "Creature #{id} (unit #{guid}) at #{x}, #{y}, #{z}, yaw #{degrees}#{tipped}."
  end

  defp placed(zone) do
    with {:ok, text} <- File.read(places_path(zone)), {:ok, %{} = placed} <- Jason.decode(text), do: placed, else: (_ -> %{})
  end

  defp note_placed(zone, guid, entry),
    do: File.write(places_path(zone), Jason.encode!(Map.put(placed(zone), to_string(guid), entry), pretty: true))

  defp placed_text(zone) do
    case placed(zone) do
      empty when empty == %{} -> "Nothing placed in this world yet."
      placed -> Enum.map_join(placed, " | ", fn {_, e} ->
          tipped = if e["pitch"] || e["roll"], do: " pitch #{e["pitch"]} roll #{e["roll"]}", else: ""
          "#{e["creature_id"]}: #{Enum.join(e["position"], ", ")} yaw #{e["yaw"]}#{tipped}"
        end)
    end
  end

  # In the checkout's untracked `.tmp/places` when the server runs from one, else the system's temporary directory.
  defp places_path({world_id, _instance}) do
    local = Path.join([File.cwd!(), ".tmp", "places"])
    dir = if File.dir?(Path.join(File.cwd!(), ".tmp")) and File.mkdir_p(local) == :ok, do: local, else: System.tmp_dir!()
    Path.join(dir, "world-#{world_id}.json")
  end

  @aura_usage "Usage: /c script aura [off] <spell id>"

  defp gm_aura(id, mode, zone, guid) do
    case Integer.parse(id) do
      {spell4_id, ""} when spell4_id > 0 ->
        case Instance.scripts(zone, {:gm_aura, guid, spell4_id, mode}) do
          :ok when mode == :on -> "Aura #{spell4_id} on you (off with /c script aura off #{spell4_id})."
          :ok -> "Aura #{spell4_id} taken off you."
          _ -> "The zone did not take the aura."
        end

      _ ->
        @aura_usage
    end
  end

  # A world with several world bosses: `/c script signal summon metal-maw` names one; without a name the boss
  # whose anchor is nearest the GM hears it (BezgelorWorld.Scripts.WorldBoss.mine?/2).
  defp signal(name, boss, zone, guid) do
    Logger.info("[Script] GM #{guid} signals #{name}#{boss && " (#{boss})"} in zone #{inspect(zone)}")

    position =
      case Instance.get_entity(zone, guid) do
        {:ok, %{position: position}} -> position
        _ -> nil
      end

    data = %{gm: guid, position: position} |> then(&if(boss, do: Map.put(&1, :boss, boss), else: &1))
    :ok = Instance.scripts(zone, {:signal_maps, name, data})
    "Signal #{name} sent to this zone's map scripts#{boss && " (boss #{boss})"}."
  end
end

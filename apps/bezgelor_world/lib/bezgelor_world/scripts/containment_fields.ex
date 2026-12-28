defmodule BezgelorWorld.Scripts.ContainmentFields do
  @moduledoc """
  Creatures held behind a force field that a switch lowers (Western Grimvault, world 1061). GitHub #3228 (player
  report 3654): "Power Corrupts" (8600), whose Eldan Circuits Alpha and Beta did not lower the fields round Megawatt
  and Gigawatt. "Big Game Hunters" (8583) holds its four clones the same way, on platforms with a Cage Override
  Console each.

  The field is a door object (entity type 4) on a map prop. The zone left it unspawned, so the client kept the map's
  shut prop and blocked the way for good. The switch's activate spell opens nothing, it signals (RavelSignal rows: one
  to the units within 100 m, 200 m for a console, as the cast ends and, for the circuits, one to the circuit itself 15
  s later), so a script has to answer it. `Zone.Creatures` spawns the fields shut (`@scripted_doors`), and here:

    * a used switch lowers its field for everybody: StandState State2, the pillars as they were and no field (the
      recordings; State1, a door's open one, folds the pillars together). While a field stands, what it holds is out
      of every fight: nobody can target, hurt or pull it, and it notices nobody. Lowered, it is an ordinary creature
      again;
    * a used circuit is gone for 15 s for everybody in the zone: the map's own circuit it stands on shows then, with
      green lamps and nothing to use, as in the recordings; the unit has red ones, whatever StandState it is sent
      (seen in the client). A console, whose spell has no second signal, is shown as in use to the players round it
      until the field is back. A player who comes meanwhile is offered either, and a further use starts the times of
      the switch and of the field again;
    * the pipe from a circuit to its field is lit green (StandState State0; the captured one shows it red);
    * the field comes back `open_ms/0` after the last use, but not while its creature fights or runs home from a
      fight, nor while a player, alive or dead, is within `clearance/0` of its middle. It looks again every 5 s until
      then.

  Two recordings from the retail servers ([2018](https://www.youtube.com/watch?v=xZeLIMBL320&t=1709),
  [2017](https://www.youtube.com/watch?v=Bfzosh-Ny0w&t=1053)) show the order and the times: the cast of 3 s, the
  lamps, the field gone 2.5 s later, the lamps green, and seen red again 20 s after the use, a field still down 63 s
  after its use and one back 82 s after. Designed (docs/design/designed-values.md, "Containment fields of Western
  Grimvault"): the time between those two, the clearance, and that a standing field keeps its creature out of every
  fight. No recording of 8583 was found: its fields follow those of 8600 ("Cages of Big Game Hunters").

  Logs `[Field]`.
  """
  use BezgelorWorld.Script, map: 1061

  require Logger

  alias BezgelorProtocol.CreatureView
  alias BezgelorProtocol.Packets.World.ServerUnitInUse
  alias BezgelorWorld.Script.Context

  # field: the door object; holds: the creature behind it; switch: what lowers it; away_ms: how long a used switch is
  # gone (nil: it stays, shown as in use until the field is back); pipe: the lit pipes between the two.
  @fields [
    # Power Corrupts (8600): Megawatt behind Circuit Alpha, Gigawatt behind Circuit Beta.
    %{field: 51_768, holds: 51_559, switch: 51_758, away_ms: 15_000, pipe: 51_766},
    %{field: 51_770, holds: 51_771, switch: 51_765, away_ms: 15_000, pipe: 51_767},
    # Big Game Hunters (8583): the clones of the Darkspeaker, the Bosun, the Forgemaster and the Invoker. Each kind of
    # cage stands on a second platform too, empty and with no console.
    %{field: 51_713, holds: 51_818, switch: 51_715, away_ms: nil, pipe: nil},
    %{field: 51_827, holds: 43_075, switch: 51_824, away_ms: nil, pipe: nil},
    %{field: 51_828, holds: 51_819, switch: 51_825, away_ms: nil, pipe: nil},
    %{field: 51_829, holds: 51_823, switch: 51_826, away_ms: nil, pipe: nil}
  ]
  @by_switch Map.new(@fields, &{&1.switch, &1})

  @open_ms 75_000
  @look_again_ms 5_000
  # Over the 8.6 m from its middle at which a standing field stops a player (the client, at Gigawatt's; the player of
  # report 3654 stood as far from Megawatt's). The fields of 8583 have another model and were not measured.
  @clearance 9.0
  # A field's middle and the creature in it are up to 5.2 m apart in the captures.
  @beside 10.0
  # A field's StandStates: State0 with the field, State2 without it, the pillars as they were (the recordings; State1, a
  # door's open one, folds the pillars together).
  @standing 3
  @lowered 5
  # StandState State0, a pipe's green look.
  @lit 3
  @held %{
    passive: true,
    never_fights: true,
    invulnerable: true,
    untargetable: true,
    cc_immune: true,
    ambient_emotes: true
  }

  @doc "The fields: `[%{field, holds, switch, away_ms, pipe}]`, by Creature2 id."
  def fields, do: @fields

  @doc "How long a field stays down after its switch is used (ms)."
  def open_ms, do: @open_ms

  @doc "How near its middle a player keeps a field from coming back (m)."
  def clearance, do: @clearance

  @impl true
  def on_load(ctx) do
    placed = for f <- @fields, unit = place(f, ctx), into: %{}, do: {f.switch, unit}

    actions =
      for {_switch, %{creature: creature}} <- placed, do: {:set_flags, creature, @held}

    pipes =
      for %{pipe: pipe} when pipe != nil <- @fields,
          do: {:keep_stand_state, {:creature_id, pipe}, @lit}

    {actions ++ pipes, %{placed: placed, uses: %{}, used: %{}}}
  end

  @impl true
  def on_activate(player, %{creature_id: switch, guid: guid, position: at}, kind, ctx)
      when kind != :scan do
    s = Context.state(ctx)

    case s.placed[switch] do
      nil ->
        :ok

      %{field: field, creature: creature} ->
        f = @by_switch[switch]
        uses = Map.get(s.uses, switch, 0) + 1

        Logger.info(
          "[Field] #{Map.get(player, :name)} lowers field #{f.field} (#{field}) with #{switch}"
        )

        {[
           {:keep_stand_state, field, @lowered},
           {:clear_flags, creature, Map.keys(@held)},
           {:timer, {:raise, switch}, @open_ms, uses}
         ] ++ used(f, guid, at, uses, ctx),
         %{s | uses: Map.put(s.uses, switch, uses), used: Map.put(s.used, switch, {guid, at})}}
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # Only the latest use of a switch raises its field again.
  @impl true
  def on_timer({:raise, switch}, uses, ctx) do
    s = Context.state(ctx)
    %{field: field, creature: creature, middle: middle} = s.placed[switch]

    cond do
      s.uses[switch] != uses ->
        :ok

      busy?(creature, ctx) or beside?(middle, ctx) ->
        [{:timer, {:raise, switch}, @look_again_ms, uses}]

      true ->
        Logger.info("[Field] field #{@by_switch[switch].field} (#{field}) is back")

        [{:keep_stand_state, field, @standing}, {:set_flags, creature, @held}] ++
          free(@by_switch[switch], s, ctx)
    end
  end

  def on_timer({:back, switch}, uses, ctx) do
    s = Context.state(ctx)
    {guid, _at} = s.used[switch]
    if s.uses[switch] == uses, do: [{:show_to, :players, guid}], else: :ok
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # The field and the creature in it: the pair that stands together (the "Big Game Cages" have a second, empty one).
  defp place(f, ctx) do
    pairs =
      for %{guid: field, position: middle} <- Context.creatures(ctx, f.field),
          %{guid: creature, position: at} <- Context.creatures(ctx, f.holds),
          distance = Context.distance(middle, at),
          distance <= @beside,
          do: {distance, %{field: field, creature: creature, middle: middle}}

    case Enum.min_by(pairs, &elem(&1, 0), fn -> nil end) do
      nil ->
        Logger.warning("[Field] field #{f.field} or its creature #{f.holds} is not in the zone")
        nil

      {_distance, unit} ->
        unit
    end
  end

  # In a fight, or on its way home from one.
  defp busy?(creature, ctx) do
    case Context.creature(ctx, creature) do
      %{ai_state: state} -> state in [:combat, :evade]
      nil -> false
    end
  end

  # A player within the clearance as seen from above (a field's middle can be some metres over the floor), the dead too:
  # they wake where they lie.
  defp beside?({x, y, z} = middle, ctx) do
    Enum.any?(Context.players(ctx), fn %{position: {px, _py, pz} = at} ->
      Context.distance(at, middle) <= @clearance + @beside and
        Context.distance({px, y, pz}, {x, y, z}) <= @clearance
    end)
  end

  defp used(%{away_ms: nil}, guid, at, _uses, ctx), do: offered(guid, at, false, ctx)

  defp used(%{away_ms: ms, switch: switch}, guid, _at, uses, _ctx),
    do: [{:hide_from, :players, guid}, {:timer, {:back, switch}, ms, uses}]

  # The field is back: a console can be used again.
  defp free(%{away_ms: nil, switch: switch}, s, ctx) do
    {guid, at} = s.used[switch]
    offered(guid, at, true, ctx)
  end

  defp free(_f, _s, _ctx), do: []

  # The client takes the mark, the highlight and the prompt off a unit in use. Told to everybody whose client can know
  # the switch, the dead too: it is said once.
  defp offered(guid, at, offered?, ctx) do
    for %{guid: player, position: position} <- Context.players(ctx),
        Context.distance(position, at) <= CreatureView.forget_range(),
        do: {:packet, player, %ServerUnitInUse{unit_id: guid, in_use: not offered?}}
  end

  defmodule Lines do
    @moduledoc """
    What the held creatures say as a fight starts and as they die: the texts of their Creature2ActionText rows (960
    to 965; the Clone of the Darkspeaker's has none for the start), each with a chance of 100 %; the Clone of the
    Invoker's row names two for the start with no chance, and it stays silent then. A speech bubble only: the
    2017 recording's chat log shows an "[NPC Say]" line of the Caretaker's (16:24) and none of theirs during and after
    both fights (17:44 to 17:53, 18:43 to 18:52).
    """
    use BezgelorWorld.Script, creature: [51_559, 51_771, 51_818, 43_075, 51_819, 51_823]

    alias BezgelorWorld.Script.Context

    @lines %{
      51_559 => %{fight: [558_918, 558_919], death: [558_920]},
      51_771 => %{fight: [558_922, 558_923, 558_925], death: [558_924]},
      51_818 => %{fight: [], death: [559_031, 559_032]},
      43_075 => %{fight: [559_063], death: [559_064]},
      51_819 => %{fight: [559_070, 559_071, 559_072], death: [559_073, 559_074]},
      51_823 => %{fight: [], death: [559_082, 559_083, 559_084]}
    }

    @doc "The lines by Creature2 id: `%{fight: [text ids], death: [text ids]}`, one of each said."
    def lines, do: @lines

    @impl true
    def on_enter_combat(_target, ctx), do: say(ctx, :fight)

    @impl true
    def on_death(_killer, ctx), do: say(ctx, :death)

    defp say(ctx, when_) do
      with %{creature_id: id} <- Context.owner(ctx),
           [_ | _] = lines <- @lines[id][when_] do
        [{:say, :self, {:line, Enum.random(lines)}}]
      else
        _ -> :ok
      end
    end
  end
end

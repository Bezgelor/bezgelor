defmodule BezgelorWorld.Scripts.Housing.DumpDiving do
  @moduledoc """
  Dump Diving (challenge 739), the challenge of the Garbage Dump (plug 345): "Dive into the garbage
  dump and find hidden treasures", 50 in 4:10. The six usable piles of the dump ("The Pile!",
  Creature2 42276, 42371, 42375, 42376, 42377 and 42372) are placed on its mound by
  `BezgelorWorld.Housing.PlugChallenges` and `Zone.HousingPlugs`; this module is their script.

  What retail did (docs/research/2026-12-19-housing-plug-challenges.md: four recordings, a player's
  description and the client tables):

    * a pile is a vehicle of one seat (UnitVehicle 463): "Enter The Pile!" seats the player in it,
      hidden, and a "Search for Treasure" minigame opens (castMethod 5, "Click the key at the
      precise times"), harder the higher the pile: one mark at the foot and on the upper slope, two
      at the chimney's top;
    * passed, the player is thrown out of the pile, slimed, onto the grass at the mound's foot, the
      same spot for every dive from one pile, next to a Slime Covered Treasure lying there; killing it
      counts: the chimney's Massive one 10, the upper piles' Large ones 7, the foot's Small ones 1;
    * a pile can be used again at once, and the challenge's clock starts with the first dive;
    * the client offers a pile's use only while Dump Diving runs and the player is out of combat
      and not being thrown (its AnimState prerequisites 16624 and the like, and 40658).

  Designed (docs/design/designed-values.md, "Housing plug challenges"): which pile is which (`piles/0`:
  its search spell, its treasure, where the player lands and where the treasure lies), the flight
  (`flight/0`), the normal Slime Covered Treasure's 2 (`points/1`), and failing the minigame: the
  player is thrown out with no treasure and a Stinky monster from the challenge's reward pane comes
  instead (Jabbithole: "a failure spawns a Stinky Canimid"), which counts 1. As the client offers the
  piles only while the challenge runs, a player who comes within `start_range/0` of a pile starts it
  (the recordings show the clock appear as the first dive's minigame opens).

  Logs `[DumpDiving]`.
  """
  use BezgelorWorld.Script,
    creature: [42_276, 42_371, 42_375, 42_376, 42_377, 42_372],
    name: "ThePile"

  require Logger

  alias BezgelorWorld.Housing.PlugChallenges
  alias BezgelorWorld.Script.Context

  @challenge 739
  @knockback 42_759

  @small 42_349
  @treasure 42_414
  @large 42_415
  @massive 42_416
  @stinkies [42_322, 42_400, 42_413, 42_417]

  # Each pile: where it stands (the layout), its "Search for Treasure" spell (the minigame), its
  # treasure, where its diver lands and where the treasure lies, as offsets from the Garbage Dump
  # cell's centre and ground (world 1963). The grass round the mound is 2.12 m under the cell's
  # ground; the landing spots are outward from the mound and on the plot.
  @piles %{
    # Highest: the chimney's top; thrown north.
    42_372 => %{
      search: 42_784,
      treasure: @massive,
      landing: {-0.5, -2.12, -26.0},
      lies: {-0.5, -2.12, -23.5}
    },
    # High 1: the chimney's foot on the mound's top; thrown east.
    42_376 => %{
      search: 42_780,
      treasure: @large,
      landing: {14.0, -2.12, -11.0},
      lies: {12.0, -2.12, -10.0}
    },
    # High 2: the upper slope above the red armchair; thrown south.
    42_377 => %{
      search: 42_780,
      treasure: @large,
      landing: {-3.5, -2.12, 23.0},
      lies: {-3.0, -2.12, 20.5}
    },
    # Med 2: the middle of the west slope; thrown west.
    42_375 => %{
      search: 42_779,
      treasure: @treasure,
      landing: {-15.0, -2.12, -3.5},
      lies: {-13.0, -2.12, -3.0}
    },
    # Low: the east foot, by the pipes; thrown east.
    42_276 => %{
      search: 42_745,
      treasure: @small,
      landing: {14.0, -2.12, 9.0},
      lies: {12.3, -2.12, 7.9}
    },
    # Low 2: the south-west foot; thrown south-west.
    42_371 => %{
      search: 42_745,
      treasure: @small,
      landing: {-10.5, -2.12, 18.5},
      lies: {-9.0, -2.12, 16.5}
    }
  }

  @doc "Challenge 739."
  def challenge, do: @challenge

  @doc "The piles, by Creature2 id: `%{search: spell4_id, treasure: creature_id, landing: offset, lies: offset}`."
  def piles, do: @piles

  @doc "A pile's entry, or nil."
  def pile(creature_id), do: Map.get(@piles, creature_id)

  @doc "The Slime Covered Treasures: Small, normal, Large and Massive."
  def treasures, do: [@small, @treasure, @large, @massive]

  @doc "The Stinky monsters of the challenge's reward pane (TargetGroup 5538)."
  def stinkies, do: @stinkies

  @doc """
  What a find counts when it is killed: the Massive treasure 10, the Large 7, the Small 1 (the
  recordings), the normal one 2 (a player's description), a Stinky monster 1 (designed).
  """
  def points(@massive), do: 10
  def points(@large), do: 7
  def points(@treasure), do: 2
  def points(@small), do: 1
  def points(id) when id in @stinkies, do: 1
  def points(_id), do: 0

  @doc "How close to a pile a player starts the challenge (m; the piles' use spell 1817 reaches 5 m)."
  def start_range, do: 5.0

  @doc "How long between two starts tried for a player at a pile (ms; one on cooldown is refused)."
  def start_retry_ms, do: 10_000

  @doc "How often a pile looks for players come to it (ms)."
  def watch_ms, do: 500

  @doc "How long after the player is seated the minigame opens (ms; recordings: 0.5 to 0.75 s)."
  def search_ms, do: 500

  @doc "How long a diver can stay in a pile before it puts them out with nothing (ms)."
  def dive_limit_ms, do: 12_000

  @doc """
  The throw out of a pile: the server flies the player to the landing spot (ms, metres of arc).
  The client's Garbage Pile Knockback (42759) is a ForcedMove of 15 m in 0.5 s; the recordings show
  a flight of 0.5 to 1 s.
  """
  def flight, do: %{ms: 900, height: 4.0}

  @doc "How long a treasure or a Stinky monster lies there before it is gone (ms; Spell4 84373 \"Decomposing\")."
  def decompose_ms, do: 60_000

  # -- hooks ----------------------------------------------------------------------------

  @impl true
  def on_load(_ctx) do
    {[
       {:set_flags, :self, %{passive: true, stationary: true, invulnerable: true}},
       {:auto_attack, :self, false},
       {:timer, :watch, watch_ms()}
     ], %{starts: %{}}}
  end

  # Players come to the pile: the challenge starts for one it does not run for.
  @impl true
  def on_timer(:watch, _data, ctx) do
    s = Context.state(ctx)
    now = Context.now(ctx)

    players =
      case Context.owner(ctx) do
        %{position: position} -> Context.players_in_range(ctx, position, start_range())
        _ -> []
      end

    {starts, s} =
      Enum.reduce(players, {[], s}, fn %{guid: p}, {actions, s} ->
        if Context.challenge(ctx, p, @challenge) == nil and
             now - Map.get(s.starts, p, now - start_retry_ms()) >= start_retry_ms(),
           do:
             {actions ++ [{:challenge, p, :start, @challenge}],
              %{s | starts: Map.put(s.starts, p, now)}},
           else: {actions, s}
      end)

    {starts ++ [{:timer, :watch, watch_ms()}], s}
  end

  # Seated: the minigame opens.
  def on_timer({:search, player}, _data, ctx) do
    with true <- inside?(ctx, player), %{search: search} <- pile(own_id(ctx)) do
      [{:player_cast, player, search, :self}]
    else
      _ -> :ok
    end
  end

  # Too long inside (the minigame was closed): out, with nothing.
  def on_timer({:eject, player}, _data, ctx),
    do: if(inside?(ctx, player), do: [{:leave_vehicle, player}], else: :ok)

  def on_timer(_name, _data, _ctx), do: :ok

  # "Enter The Pile!": the player is seated in it (Zone.VehicleSeats).
  @impl true
  def on_activate(%{guid: player}, _unit, _kind, ctx) do
    Logger.debug(
      "[DumpDiving] #{player} dives into pile #{own_id(ctx)} on plot #{inspect(plot(ctx))}"
    )

    start =
      if Context.challenge(ctx, player, @challenge) == nil,
        do: [{:challenge, player, :start, @challenge}],
        else: []

    start ++
      [
        {:timer, {:search, player}, search_ms()},
        {:timer, {:eject, player}, dive_limit_ms()}
      ]
  end

  # The minigame passed (its spell executed: `BezgelorWorld.Scripts.Housing.SearchForTreasure`).
  @impl true
  def on_signal(:searched, %{player: player}, ctx) do
    with true <- inside?(ctx, player), %{treasure: treasure} <- pile(own_id(ctx)) do
      throw_out(ctx, player, treasure, false)
    else
      _ -> :ok
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  # The minigame failed: thrown out, and a Stinky monster comes instead of a treasure.
  @impl true
  def on_interaction_failed(%{guid: player}, _unit, _spell4_id, ctx) do
    if inside?(ctx, player),
      do: throw_out(ctx, player, Enum.random(@stinkies), true),
      else: :ok
  end

  # Is the player in this pile? (Its seat says so: a diver can climb out by themself, and into another one.)
  defp inside?(ctx, player), do: Context.seated_in(ctx, player) == ctx.owner

  defp throw_out(ctx, player, find, aggro?) do
    with %{landing: landing, lies: lies} <- pile(own_id(ctx)),
         %{} = area <- (Context.spawn_data(ctx) || %{})[:area] do
      data = Map.take(Context.spawn_data(ctx) || %{}, [:plot, :plug])

      [
        {:cancel_timer, {:eject, player}},
        {:spawn, find, PlugChallenges.place(lies, area),
         keep_height: true, level: 6, aggro: aggro?, tag: :find, script_data: data},
        {:leave_vehicle, player},
        {:push, player, PlugChallenges.place(landing, area), flight: flight()},
        {:visual, player, @knockback, as_target: true}
      ]
    else
      _ -> [{:cancel_timer, {:eject, player}}, {:leave_vehicle, player}]
    end
  end

  defp own_id(ctx), do: with(%{creature_id: id} <- Context.owner(ctx), do: id)
  defp plot(ctx), do: (Context.spawn_data(ctx) || %{})[:plot]
end

defmodule BezgelorWorld.Scripts.Housing.SearchForTreasure do
  @moduledoc """
  "Search for Treasure" (Spell4 42745, 42779, 42780, 42784), the minigame a Garbage Dump pile opens
  for its diver: the spell has only a RavelSignal for retail's script, so its execution (the minigame
  passed) is told to the piles (`BezgelorWorld.Scripts.Housing.DumpDiving`), whose diver it is.
  """
  use BezgelorWorld.Script, spell: [42_745, 42_779, 42_780, 42_784]

  alias BezgelorWorld.Scripts.Housing.DumpDiving

  @impl true
  def on_cast(player, _spell4_id, _hit, _ctx) do
    for id <- Map.keys(DumpDiving.piles()),
        do: {:signal, {:creature_id, id}, :searched, %{player: player}}
  end
end

defmodule BezgelorWorld.Scripts.Housing.DumpFind do
  @moduledoc """
  What a Garbage Dump pile throws out with its diver (`BezgelorWorld.Scripts.Housing.DumpDiving`): a
  Slime Covered Treasure (Creature2 42349, 42414, 42415, 42416), which never attacks, or a Stinky
  monster (42322, 42400, 42413, 42417). Killed, it counts `DumpDiving.points/1` for its killer's Dump
  Diving; left alone, it is gone after `DumpDiving.decompose_ms/0`.
  """
  use BezgelorWorld.Script,
    creature: [42_349, 42_414, 42_415, 42_416, 42_322, 42_400, 42_413, 42_417],
    name: "DumpFind"

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.DumpDiving

  @impl true
  def on_load(ctx) do
    passive =
      if own_id(ctx) in DumpDiving.treasures(),
        do: [{:set_flags, :self, %{passive: true}}, {:auto_attack, :self, false}],
        else: []

    passive ++ [{:timer, :decompose, DumpDiving.decompose_ms()}]
  end

  @impl true
  def on_timer(:decompose, _data, _ctx), do: [{:despawn, :self}]
  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_death(killer, ctx) when is_integer(killer) do
    case DumpDiving.points(own_id(ctx)) do
      n when n > 0 -> [{:challenge, killer, {:advance, n}, DumpDiving.challenge()}]
      _ -> :ok
    end
  end

  def on_death(_killer, _ctx), do: :ok

  defp own_id(ctx), do: with(%{creature_id: id} <- Context.owner(ctx), do: id)
end

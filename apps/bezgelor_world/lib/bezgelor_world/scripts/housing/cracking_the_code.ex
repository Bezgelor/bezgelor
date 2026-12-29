defmodule BezgelorWorld.Scripts.Housing.CrackingTheCode do
  @moduledoc """
  Cracking the Code (challenge 632), the challenge of the Eldan Excavation (plug 306): "Crack the
  code before time runs out", 20 points in 1:40. Its four units stand on the plot by
  `BezgelorWorld.Housing.PlugChallenges` and `Zone.HousingPlugs`, with the Research Desk that starts
  it. This script is the Decryption Machine's (Creature2 37741) and keeps each player's place in the
  code; the desk and the other three tell it when they are used
  (`BezgelorWorld.Scripts.Housing.CodeObject`).

  What retail did (docs/research/2026-12-19-housing-plug-challenges.md; a recording, and the client
  tables): each of the four units is used through its own client-side interaction, and the
  Datachron names one unit at a time:

    * the **Decryption Machine** (37741, "Deciphering the Eldan Data", a memory game: "Memorize and
      repeat the pattern shown."): +3, "Decipher the Eldan Data at the Decryption Machine!" (text
      374633);
    * the **Curious Power Module** (37742, "Overloading the Curious Power Module", a two-mark timing
      bar): +2, "Overload the Curious Power Module!" (374583);
    * the **Eldan Fragments** (37740, "Examining the Eldan Fragments", press and hold): +1, "Examine
      the Eldan Fragments!" (374590);
    * the **Ancient Eldan Statue** (37743, "Inspecting the Ancient Eldan Statue", rapid tap): +1,
      "Inspect the Ancient Eldan Statue!" (374629).

  The recording's order was the machine, then the other three, then the machine again: Machine,
  Fragments, Module, Statue, Machine, Module, Fragments, Statue, Machine, Fragments, Module, and the
  challenge completed at 20 (3 x 3 + 3 x 2 + 3 x 1 + 2 x 1). The player was at the machine when
  the interface came back with the challenge running; what started it is not seen.

  The client says who starts it. The four units are drawn with uiFlags 0x80 and their animation
  state prerequisite (14687) is "challenge 632 is active", so the client lets a player use them
  only while the challenge runs. The plug's **Research Desk** (41266, "Analyzing Research Notes",
  the generic Activate 116, 1.5 s, 5 m) has the opposite prerequisite (16340: 632 neither active
  nor on cooldown): the desk starts the challenge.

  Designed (docs/design/designed-values.md, "Housing plug challenges"):

    * the desk's use by a player who does not run the challenge starts it, and the Datachron names
      the machine, where every round begins;
    * the code goes in rounds (`round/1`): the machine, then the other three in a random order; the
      Datachron names the unit the code waits for (`hint_text/1`), said by that unit, after each
      counted use, the last one included;
    * a unit used out of turn counts nothing, and the Datachron names the awaited unit again.

  Logs `[Code]`.
  """
  use BezgelorWorld.Script, creature: [37_741], name: "DecryptionMachine"

  require Logger

  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Script.Context

  @challenge 632

  @machine 37_741
  @fragments 37_740
  @module 37_742
  @statue 37_743
  @desk 41_266

  @points %{@machine => 3, @module => 2, @fragments => 1, @statue => 1}
  @hints %{@machine => 374_633, @module => 374_583, @fragments => 374_590, @statue => 374_629}

  @datachron 23

  @doc "Challenge 632."
  def challenge, do: @challenge

  @doc "The Decryption Machine's Creature2 id (37741), the unit each round starts at."
  def machine, do: @machine

  @doc "The four units: Decryption Machine, Curious Power Module, Eldan Fragments, Ancient Eldan Statue."
  def units, do: [@machine, @module, @fragments, @statue]

  @doc "The Research Desk's Creature2 id (41266), the unit that starts the challenge."
  def desk, do: @desk

  @doc "What a use of the unit adds (the recording: +3, +2, +1, +1)."
  def points(unit), do: Map.fetch!(@points, unit)

  @doc "The Datachron line that names the unit (a text id)."
  def hint_text(unit), do: Map.fetch!(@hints, unit)

  @doc """
  A round of the code: the units in the order it waits for them, the machine first, then the other
  three as `shuffle` orders them (`Enum.shuffle/1`).
  """
  @spec round((list() -> list())) :: [non_neg_integer()]
  def round(shuffle \\ &Enum.shuffle/1), do: [@machine | shuffle.([@module, @fragments, @statue])]

  @doc "The plot a challenge unit stands on (its `script_data`), or nil."
  def plot(ctx), do: (Context.spawn_data(ctx) || %{})[:plot]

  @impl true
  def on_load(_ctx) do
    {[{:set_flags, :self, %{passive: true, stationary: true, invulnerable: true}}],
     %{waiting: %{}}}
  end

  @impl true
  def on_activate(%{guid: player}, _unit, :activate, ctx), do: used(ctx, player, @machine)
  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_signal(:code_used, %{player: player, unit: unit, plot: plot}, ctx) do
    if plot == plot(ctx), do: used(ctx, player, unit), else: :ok
  end

  def on_signal(_name, _data, _ctx), do: :ok

  @impl true
  def on_timer({:started, player}, _data, ctx) do
    if Context.challenge(ctx, player, @challenge) != nil do
      Logger.debug("[Code] #{player} started the code on plot #{inspect(plot(ctx))}")
      s = Context.state(ctx)
      [first | _] = waiting = round()
      {hint(ctx, player, first), %{s | waiting: Map.put(s.waiting, player, waiting)}}
    else
      :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # A unit of the plot was used by `player`.
  defp used(ctx, player, unit) do
    s = Context.state(ctx)

    case {Context.challenge(ctx, player, @challenge), Map.get(s.waiting, player)} do
      # Not running: the desk starts it (and the machine is named once it runs, `on_timer({:started, ...})`).
      {nil, _} when unit == @desk ->
        {[{:challenge, player, :start, @challenge}, {:timer, {:started, player}, 0}],
         %{s | waiting: Map.delete(s.waiting, player)}}

      {_, _} when unit == @desk ->
        :ok

      {nil, _} ->
        :ok

      {%{}, [^unit | rest]} ->
        counted(ctx, player, unit, rest)

      # Running, but the round it waits in is lost (another plot's run, a reload): start a round.
      {%{}, nil} when unit == @machine ->
        [@machine | rest] = round()
        counted(ctx, player, unit, rest)

      {%{}, waiting} ->
        Logger.debug("[Code] #{player} used #{unit} out of turn")
        hint(ctx, player, List.first(waiting || [@machine]))
    end
  end

  # The use counts; the next unit is named (a new round after the last of one).
  defp counted(ctx, player, unit, rest) do
    s = Context.state(ctx)
    rest = if rest == [], do: round(), else: rest
    Logger.debug("[Code] #{player} used #{unit} (+#{points(unit)}), next #{hd(rest)}")

    {[{:challenge, player, {:advance, points(unit)}, @challenge} | hint(ctx, player, hd(rest))],
     %{s | waiting: Map.put(s.waiting, player, rest)}}
  end

  # The Datachron's line, said by the unit to use next: the client draws it as a text bubble over
  # that unit, so the line points at it.
  defp hint(ctx, player, unit) do
    case BezgelorData.get_text(hint_text(unit)) do
      {:ok, text} ->
        [
          {:packet, player,
           %ServerChat{channel_type: @datachron, text: text, unit_id: unit_of(ctx, unit)}}
        ]

      :error ->
        []
    end
  end

  # The plot's unit of a Creature2 id: the one nearest the machine (each Eldan Excavation has its own).
  defp unit_of(ctx, creature_id) do
    with %{position: machine} <- Context.owner(ctx),
         [_ | _] = units <- Context.creatures(ctx, creature_id) do
      Enum.min_by(units, &Context.distance(&1.position, machine)).guid
    else
      _ -> 0
    end
  end
end

defmodule BezgelorWorld.Scripts.Housing.CodeObject do
  @moduledoc """
  The Eldan Excavation's Eldan Fragments (37740), Curious Power Module (37742), Ancient Eldan
  Statue (37743) and Research Desk (41266): a use, once its client-side interaction (the desk's
  Activate cast) succeeds, tells the plot's Decryption Machine, which starts the challenge and keeps
  the code's order (`BezgelorWorld.Scripts.Housing.CrackingTheCode`).
  """
  use BezgelorWorld.Script, creature: [37_740, 37_742, 37_743, 41_266], name: "CodeObject"

  alias BezgelorWorld.Scripts.Housing.CrackingTheCode

  @impl true
  def on_load(_ctx),
    do: [{:set_flags, :self, %{passive: true, stationary: true, invulnerable: true}}]

  @impl true
  def on_activate(%{guid: player}, %{creature_id: unit}, :activate, ctx) do
    [
      {:signal, {:creature_id, CrackingTheCode.machine()}, :code_used,
       %{player: player, unit: unit, plot: CrackingTheCode.plot(ctx)}}
    ]
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok
end

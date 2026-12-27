defmodule BezgelorWorld.Scripts.Housing.TikiLounge do
  @moduledoc """
  The Tiki Lounge (HousingPlugItem 377, a 1x1 plot plug; GitHub #1020). A finished plug stands the bar's Service
  Bell (Creature2 45840), the Lounge Events board (45957) and drinks on the cell's bar, sign and tables
  (`BezgelorWorld.Housing.Plugs.prop_units/2`). Research: `docs/research/2026-12-23-housing-useful-plugs.md`.

  **From the client tables** (reference):

    * The bell (Spell4 44781) shows ActionBarShortcutSet 417: a bartender to choose, Mojo, Lana or Biff
      (44782 to 44784), and Cancel (45358). The board (44851) shows set 418: Speed Dating Night (44852), Trivia
      Night (44853), an end to the event (45360) and Cancel (45356). Every button only tells the server.
    * Speed Dating Night is four Lopp girls and four Lopp boys with a "Dating Point" for each boy; Trivia Night is
      Thunkit, the "Trivia Master", and four bar patrons. What they say is in the client's texts.
    * A drink is used with a two second Activate (47201), and three spells of the lounge last 8 s: Packs a Punch
      (45013), Blackout (45014) and Disorient (45015).

  **From an archived fan database** (reference, to the metre): where each of them stood.

  **Designed** (docs/design/designed-values.md, "Tiki Lounge"): who says which line and when, who is right, which
  drink does what (the two lists in the order of their ids), and that a lounge opens with Mojo behind the bar and a
  Trivia Night, which the bell and the board change. The bars go with the plug
  (`BezgelorWorld.Scripts.Housing.PlugBars`). Logs `[Script] TikiLounge`.
  """
  use BezgelorWorld.Script, map: 1229

  alias BezgelorCore.Telegraph
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.PlugUnits

  @plug 377
  @bell 45_840
  @board 45_957
  @bell_bar 44_781
  @board_bar 44_851

  # Coconut Cocktail, Lopp Sweetwine, Aged Brew => what drinking it does.
  @drinks %{46_168 => 45_013, 46_174 => 45_014, 46_177 => 45_015}

  @buttons %{
    44_782 => {:bartender, 45_765},
    44_783 => {:bartender, 45_888},
    44_784 => {:bartender, 45_891},
    45_358 => {:cancel, @bell_bar},
    44_852 => {:event, :dating},
    44_853 => {:event, :trivia},
    45_360 => :no_event,
    45_356 => {:cancel, @board_bar}
  }

  # Who is there when the lounge opens.
  @first_bartender 45_765
  @first_event :trivia
  @look_ms 2_000
  # The bartender greets who comes this near to the bell (m), once in a while.
  @bar_reach 6.0
  @greet_again_ms 60_000

  # Behind the bar.
  @bartender_place {-0.5, -0.1, -1.0}
  @in_front {-0.5, -0.1, 6.0}
  # Mojo, Lana, Biff => what they greet with.
  @greetings %{
    45_765 => [425_251, 425_252, 425_254, 425_257, 425_258],
    45_888 => [425_259, 425_260, 425_261, 425_266, 425_267],
    45_891 => [425_269, 425_270, 425_271, 425_272, 425_273]
  }

  @thunkit 46_029
  @grulgg 46_030
  @ikati 46_031
  @ranfo 46_034
  @blimmu 46_037

  @pika 45_962
  @maya 45_963
  @kaila 45_965
  @zuva 45_966
  @aki 45_968
  @panki 45_969
  @beni 45_970
  @niki 45_974

  # Who comes to an event: Creature2 id => {place, the place looked at}, from the plot's centre.
  @guests %{
    trivia: %{
      @thunkit => {{1.9, -0.1, 2.9}, {0.0, -0.1, 7.0}},
      @grulgg => {{0.6, -0.1, 7.6}, {1.9, -0.1, 2.9}},
      @ikati => {{-2.6, -0.1, 5.7}, {1.9, -0.1, 2.9}},
      @ranfo => {{-5.6, -0.1, 3.6}, {1.9, -0.1, 2.9}},
      @blimmu => {{4.4, -0.1, 5.2}, {1.9, -0.1, 2.9}}
    },
    dating: %{
      @panki => {{-3.5, -0.1, 0.4}, {-5.6, -0.1, 1.4}},
      @zuva => {{-5.6, -0.1, 1.4}, {-3.5, -0.1, 0.4}},
      @niki => {{-2.4, -0.1, 3.2}, {-2.6, -0.1, 5.6}},
      @maya => {{-2.6, -0.1, 5.6}, {-2.4, -0.1, 3.2}},
      @beni => {{2.4, -0.1, 3.8}, {4.6, -0.1, 4.6}},
      @pika => {{4.6, -0.1, 4.6}, {2.4, -0.1, 3.8}},
      @aki => {{0.7, -0.1, 4.7}, {0.7, -0.1, 6.9}},
      @kaila => {{0.7, -0.1, 6.9}, {0.7, -0.1, 4.7}}
    }
  }

  # What is said at an event, over and over: `{who, text id, ms until the next}`.
  @scenes %{
    trivia: [
      {@thunkit, 423_536, 7_000},
      {@grulgg, 423_567, 5_000},
      {@blimmu, 423_564, 5_000},
      {@thunkit, 423_585, 12_000},
      {@thunkit, 423_537, 7_000},
      {@ikati, 423_562, 6_000},
      {@grulgg, 423_560, 5_000},
      {@thunkit, 423_582, 12_000},
      {@thunkit, 423_538, 7_000},
      {@ikati, 423_563, 5_000},
      {@blimmu, 423_568, 5_000},
      {@ranfo, 423_565, 5_000},
      {@thunkit, 423_584, 20_000}
    ],
    dating: [
      {@aki, 423_990, 6_000},
      {@niki, 423_922, 6_000},
      {@panki, 423_859, 6_000},
      {@beni, 423_999, 6_000},
      {@aki, 423_991, 6_000},
      {@niki, 423_923, 6_000},
      {@panki, 423_860, 6_000},
      {@beni, 424_000, 6_000},
      {@aki, 423_992, 6_000},
      {@niki, 423_924, 6_000},
      {@panki, 423_861, 6_000},
      {@beni, 424_001, 6_000},
      {@aki, 423_993, 6_000},
      {@niki, 423_925, 6_000},
      {@panki, 423_865, 6_000},
      {@beni, 424_003, 15_000}
    ]
  }

  @first_line_ms 3_000
  # A player anywhere on the plot is within this of its bell and board (m).
  @plot_reach 25.0

  @doc "The Service Bell's and the Lounge Events board's Creature2 ids."
  def fixtures, do: {@bell, @board}

  @doc "The Spell4 ids of the two bars: the bell's, the board's."
  def bars, do: [@bell_bar, @board_bar]

  @doc "Who is there when the lounge opens: the bartender's Creature2 id and the event."
  def opening, do: {@first_bartender, @first_event}

  @doc "What each button (Spell4 id) of the two bars asks of the script."
  def buttons, do: @buttons

  @doc "Each drink's Creature2 id => the Spell4 it puts on who drinks it."
  def drinks, do: @drinks

  @doc "Each bartender's Creature2 id => the text ids of the greetings."
  def greetings, do: @greetings

  @doc "Who comes to `:dating` or `:trivia`: Creature2 id => `{place, the place looked at}`."
  def guests(event), do: Map.fetch!(@guests, event)

  @doc "What is said at `:dating` or `:trivia`, in order: `{Creature2 id, text id, ms until the next}`."
  def scene(event), do: Map.fetch!(@scenes, event)

  # `opened`: the boards whose first evening has begun. `greeted`: player => when a bartender last greeted them.
  @impl true
  def on_load(_ctx), do: {[{:timer, :look, @look_ms}], %{opened: MapSet.new(), greeted: %{}}}

  # -- the drinks -----------------------------------------------------------------------------------------

  @impl true
  def on_activate(%{guid: player}, %{creature_id: drink}, kind, _ctx)
      when is_map_key(@drinks, drink) and kind in [:activate, :plain],
      do: [{:apply_aura, player, Map.fetch!(@drinks, drink)}]

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # -- the buttons ----------------------------------------------------------------------------------------

  # A button was pressed (`Buttons`).
  @impl true
  def on_signal(:tiki, %{player: player, button: button}, ctx) do
    case Context.player(ctx, player) do
      %{} = view -> pressed(button, view, ctx)
      nil -> :ok
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  defp pressed({:cancel, bar}, %{guid: player}, ctx), do: PlugUnits.put_away(ctx, player, [bar])

  defp pressed({:bartender, creature_id}, %{position: at} = view, ctx) do
    case PlugUnits.nearest(ctx, @bell, at, @plot_reach) do
      %{guid: bell} = unit ->
        [{:log, :info, "#{view.name} chose bartender #{creature_id} at bell #{bell}"}] ++
          PlugUnits.despawn(ctx, {:bartender, bell}) ++
          bring_bartender(unit, creature_id) ++ [greeting(bell, creature_id)]

      nil ->
        :ok
    end
  end

  defp pressed({:event, event}, %{position: at} = view, ctx) do
    case PlugUnits.nearest(ctx, @board, at, @plot_reach) do
      %{guid: board} = unit ->
        [{:log, :info, "#{view.name} started #{event} at board #{board}"} | send_home(ctx, board)] ++
          bring_guests(unit, event)

      nil ->
        :ok
    end
  end

  defp pressed(:no_event, %{position: at}, ctx) do
    case PlugUnits.nearest(ctx, @board, at, @plot_reach) do
      %{guid: board} -> send_home(ctx, board)
      nil -> :ok
    end
  end

  defp bring_bartender(%{guid: bell} = unit, creature_id) do
    place = PlugUnits.place(unit, @plug, :tiki_bell, @bartender_place)
    yaw = Telegraph.angle_to(place, PlugUnits.place(unit, @plug, :tiki_bell, @in_front))

    [
      {:spawn, creature_id, place, tag: {:bartender, bell}, yaw: yaw, keep_height: true},
      PlugUnits.watch(bell)
    ]
  end

  defp greeting(bell, creature_id),
    do:
      {:say, {:spawned, {:bartender, bell}},
       {:text_id, Enum.random(Map.fetch!(@greetings, creature_id))}}

  defp bring_guests(%{guid: board} = unit, event) do
    guests =
      for {creature_id, {place, looks_at}} <- guests(event) do
        place = PlugUnits.place(unit, @plug, :tiki_board, place)
        yaw = Telegraph.angle_to(place, PlugUnits.place(unit, @plug, :tiki_board, looks_at))

        {:spawn, creature_id, place,
         tag: {:guest, board, creature_id}, yaw: yaw, keep_height: true}
      end

    guests ++ [{:timer, {:line, board}, @first_line_ms, {event, 0}}, PlugUnits.watch(board)]
  end

  defp send_home(ctx, board),
    do: [
      {:cancel_timer, {:line, board}}
      | Enum.flat_map(guest_tags(board), &PlugUnits.despawn(ctx, &1))
    ]

  defp guest_tags(board),
    do: for({_event, guests} <- @guests, id <- Map.keys(guests), do: {:guest, board, id})

  # -- the evening ----------------------------------------------------------------------------------------

  # A bar without a bartender gets its first one, a board just put up its first evening, and whoever comes up to
  # the bar a greeting.
  @impl true
  def on_timer(:look, _data, ctx) do
    %{opened: opened, greeted: greeted} = Context.state(ctx)
    bells = Context.creatures(ctx, @bell)
    boards = Context.creatures(ctx, @board)

    bartenders =
      for %{guid: bell} = unit <- bells,
          Context.spawned(ctx, {:bartender, bell}) == [],
          action <- bring_bartender(unit, @first_bartender),
          do: action

    guests =
      for %{guid: board} = unit <- boards,
          board not in opened,
          action <- bring_guests(unit, @first_event),
          do: action

    now = Context.now(ctx)

    greet =
      for %{guid: bell, position: at} <- bells,
          [guid | _] <- [Context.spawned(ctx, {:bartender, bell})],
          %{creature_id: creature_id} <- [Context.creature(ctx, guid)],
          [%{guid: player} | _] <- [
            Enum.reject(
              Context.players_in_range(ctx, at, @bar_reach),
              &(now - Map.get(greeted, &1.guid, now - @greet_again_ms) < @greet_again_ms)
            )
          ],
          do: {player, greeting(bell, creature_id)}

    {bartenders ++ guests ++ Enum.map(greet, &elem(&1, 1)) ++ [{:timer, :look, @look_ms}],
     %{
       opened: MapSet.new(boards, & &1.guid),
       greeted: Map.merge(greeted, Map.new(greet, fn {player, _} -> {player, now} end))
     }}
  end

  # The next line waits while nobody is there to hear it.
  def on_timer({:line, board}, {event, n}, ctx) do
    scene = scene(event)
    {who, text, ms} = Enum.at(scene, n)
    tag = {:guest, board, who}

    with [guid | _] <- Context.spawned(ctx, tag),
         %{position: at} <- Context.creature(ctx, guid) do
      if Context.players_in_range(ctx, at, @plot_reach) == [],
        do: [{:timer, {:line, board}, @look_ms, {event, n}}],
        else: [
          {:say, guid, {:text_id, text}},
          {:timer, {:line, board}, ms, {event, rem(n + 1, length(scene))}}
        ]
    else
      _ -> :ok
    end
  end

  # The bell or the board is gone with its plug, and who it brought goes too.
  def on_timer({:watch, unit}, _data, ctx),
    do: PlugUnits.watched(ctx, unit, [{:bartender, unit} | guest_tags(unit)])

  def on_timer(_name, _data, _ctx), do: :ok

  # The bars stay in the residence.
  @impl true
  def on_remove_from_map(%{type: :player, same_instance?: true}, _ctx), do: :ok

  def on_remove_from_map(%{type: :player, guid: player}, ctx),
    do: PlugUnits.put_away(ctx, player, bars())

  def on_remove_from_map(_entity, _ctx), do: :ok

  defmodule Buttons do
    @moduledoc """
    The buttons of the Tiki Lounge's two bars (`BezgelorWorld.Scripts.Housing.TikiLounge`): one pressed with its bar
    shown tells the residence's script.
    """
    use BezgelorWorld.Script,
      spell: [44_782, 44_783, 44_784, 45_358, 44_852, 44_853, 45_360, 45_356]

    alias BezgelorWorld.Script.Context
    alias BezgelorWorld.Scripts.Housing.TikiLounge

    @impl true
    def on_cast(player, spell4_id, _targets, ctx) do
      with %{^spell4_id => button} <- TikiLounge.buttons(),
           true <- Enum.any?(TikiLounge.bars(), &Context.has_aura?(ctx, player, &1)) do
        [{:signal, :map, :tiki, %{player: player, button: button}}]
      else
        _ -> :ok
      end
    end
  end
end

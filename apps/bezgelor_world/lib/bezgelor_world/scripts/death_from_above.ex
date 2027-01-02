defmodule BezgelorWorld.Scripts.DeathFromAbove do
  @moduledoc """
  Death From Above (Quest2 4984, Exiles, Algoroc, Exo-Site 14; GitHub #4362, report 4807): "Detonate the Explosive Charges"
  (QuestObjective 7095: type 5 with no `data` and no TargetGroup). Its detonator, Spell4 27731 "Q4984 - Detonate Explosives",
  is a RavelSignal for retail's script. The client's Item2 12704 "Remote Detonator" casts it, and the quest's row does not hand
  that item out. The step was done by standing at its marker, which is where the step before it ends, and nothing blew up.

  `BezgelorWorld.Quest.Abilities` puts the detonator on the tracker for the step (`@designed_casts`). From a recording of the
  retail quest (https://www.youtube.com/watch?v=46Jcn6LOS1M&t=2447): the cast takes 2 s, then the rocks come over the edge above
  the charges and run down the whole cliff. Where they reach the gronyx on the pipe below, those break apart, and the step is
  done. The client has the way of a slide from each of the three charges, Spline2 5023 to 5025, which nothing else uses, and the
  rocks, Creature2 19359 "Q4984 - Rock Slide - Flavor Creature", whose model slides on and on.

  Designed (docs/design/designed-values.md, "The detonator of Death From Above"): a press while a blast is under way does not
  start it again, and the detonator works within `reach/0` of the cover, for the item's condition (Prerequisite 6088) is the
  trigger volume of "Take cover"; farther away a chat line says where to go. Everybody sees the slides, as the gronyx are everybody's.
  """
  use BezgelorWorld.Script, spell: [27_731], objectives: [7_095]

  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Quest.Abilities
  alias BezgelorWorld.Script.Context

  @quest 4984
  @accepted 1
  @detonator 27_731
  # WorldLocation2 14397, beside Mercenary Terek.
  @cover {4639.896, -1070.165, -4295.031}
  @reach 40.0
  @slide 19_359
  # Each charge's way down the cliff: Spline2 => its first point.
  @ways %{
    5023 => {4506.7, -956.8, -4372.7},
    5024 => {4497.4, -956.0, -4372.1},
    5025 => {4516.0, -957.2, -4373.7}
  }
  # m/s, read from the recording. The times below are after the cast, 0.3 s before the recording has them: that long after
  # it the client shows them.
  @speed 30.0
  # The Augmented Gronyx on the pipe, three of them, one under each way.
  @gronyx 19_321
  @falls_ms 1_500
  @done_ms 4_500
  # The ways are 190 to 199 m long.
  @gone_ms 8_200

  @too_far "Take cover near Mercenary Terek before you detonate the charges."

  @doc "How near the cover the charges can be set off (m)."
  def reach, do: @reach

  # The state is when each player's blast began. Age alone takes an entry out, so nobody is kept from a new one for long.
  @impl true
  def on_load(_ctx), do: {[], %{}}

  @impl true
  def on_cast(player, @detonator, _targets, ctx) do
    now = Context.now(ctx)
    under_way = Map.filter(Context.state(ctx) || %{}, fn {_player, at} -> now - at < @gone_ms end)

    with false <- is_map_key(under_way, player),
         @accepted <- Context.quest_state(ctx, player, @quest),
         %{position: at} <- Context.player(ctx, player),
         {:near, true} <- {:near, Context.distance(at, @cover) <= @reach} do
      {[
         {:timer, {:falls, player}, @falls_ms},
         {:timer, {:done, player}, @done_ms},
         {:timer, {:gone, player}, @gone_ms}
       ], Map.put(under_way, player, now)}
    else
      {:near, false} -> {[{:packet, player, ServerChat.system(@too_far)}], under_way}
      _ -> {[], under_way}
    end
  end

  @impl true
  def on_timer({:falls, player}, _data, _ctx) do
    for {way, from} <- @ways,
        slide = {:slide, player, way},
        action <- [
          # (`far_view`: the cliff's edge is up to 240 m from where the detonator works.)
          {:spawn, @slide, from, tag: slide, keep_height: true, far_view: true},
          {:set_flags, {:spawned, slide},
           %{passive: true, invulnerable: true, untargetable: true}},
          {:follow_spline, {:spawned, slide}, way, @speed}
        ],
        do: action
  end

  # (A player who is away by then does not get the step, and has the button when they are back.)
  def on_timer({:done, player}, _data, ctx) do
    step =
      if Context.quest_state(ctx, player, @quest) == @accepted,
        do: [{:advance_objective, player, Abilities.designed_cast_objective(@detonator), 1}],
        else: []

    [{:kill, {:creature_id, @gronyx}} | step]
  end

  def on_timer({:gone, player}, _data, _ctx),
    do: for({way, _from} <- @ways, do: {:despawn, {:spawned, {:slide, player, way}}})
end

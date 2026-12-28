defmodule BezgelorWorld.Scripts.DeathbringerKala do
  @moduledoc """
  The challenge of Deathbringer Kala in "Enemy at the Gates" (6175 Exile, 6373 Dominion; Wilderrun; GitHub #2366), and
  how she hands over the sword that starts "The Deathbringer's Sword" (6424, #3312), as two recordings of the retail
  quest show them ([2016](https://www.youtube.com/watch?v=WH2byMbirFI&t=1539), with the banner;
  [2018](https://www.youtube.com/watch?v=KmENzJVhUa0&t=1330), without it):

    * Using her flag, the Banner of Trials (Creature2 58529, activate spell 68534), sets it on fire: only the pole
      is left. Kala speaks three times, 6 s apart, walks down the stairs with the last line and waits at their foot.
      She attacks nobody; the player begins the fight. She can be attacked on her platform as well, with or without the banner.
    * She does not die. The hit that would kill her ends the fight: she is whole and neutral again, "Challenge and
      Defeat Deathbringer Kala" (9618 / 9774) is done, and she says she is surprised. No experience.
    * 6 s later she walks to the foot of the stairs. A second after she gets there she gives the sword: "Listen to
      Deathbringer Kala" (17953 / 17957) is done, which shows the Deathbringer's Sword (28662, Prerequisite 9951)
      beside her. 8 s later she walks away and is gone.

  From the patch notes of 20 June 2014: "She can now be attacked at any time except right after her defeat. She will
  despawn after she exits combat, after she is defeated, or in a few minutes if she is left alone in the middle of her
  vignette. Her flag should reset in all cases."

  Designed (docs/design/designed-values.md, "The Banner of Trials calls Deathbringer Kala"): how long a few minutes are
  (`idle_ms/0`), when she is back after she has gone (`return_ms/0`), and that the banner brings her back at once, and that she drops no loot. It
  answers only a player whose own quest is at the step, as the client offers it (Prerequisite 28184). A player who
  leaves before she gives the sword fights her again for it.

  What she cries as a fight starts is her Creature2ActionText (498), which the client says by itself.
  """
  use BezgelorWorld.Script, map: 22, objectives: [9618, 9774, 17_953, 17_957]

  alias BezgelorProtocol.CreatureView
  alias BezgelorProtocol.Packets.World.ServerUnitInUse
  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Script.Context

  @banner 58_529
  @kala 28_167
  # Where she was captured, on the platform.
  @place {2374.69, -719.6405, -3159.632}
  @yaw 1.069359
  # WorldLocation2 44625, at the foot of the stairs.
  @foot {2355.718, -724.9596, -3170.137}
  # She walks off along the foot of the stairs, towards the banner.
  @away {2362.0, -724.9596, -3175.5}
  # Her model's own walk (Creature2DisplayInfo 25705), as recorded.
  @walk_speed 3.0

  # "Challenge and Defeat" as `{quest, objective index}`; both steps of both quests by QuestObjective id.
  @steps [{6175, 2}, {6373, 3}]
  @defeat [9618, 9774]
  @listen [17_953, 17_957]

  # The banner's model has a State0 (whole) and a State1 (burnt); the fire is the way from the one to the other.
  @whole 3
  @burnt 4

  # Her lines on the banner's use, 6 s apart; {ms, LocalizedText}.
  @challenge [{0, 438_283}, {6_000, 438_284}, {12_000, 438_285}]
  @fire_ms 800
  @come_down_ms 12_000
  @surprised 376_701
  @gives_sword 376_808
  # VisualEffect 131 (Default_Talk), her hands as she speaks; not with her line on giving up. As far as the words carry.
  @gesture 131
  @say_range 155.0
  # After her defeat, and after she has reached the foot of the stairs.
  # (Her health comes back once the client has her neutral: it colours the bar by what she was the frame before.)
  @whole_ms 250
  @walk_ms 6_000
  @give_ms 1_000
  @leave_ms 8_000
  @gone_ms 1_750

  @fight_over_ms 100

  @idle_ms 180_000
  @return_ms 300_000

  @doc "How long a Kala the banner called waits without a fight (ms)."
  def idle_ms, do: @idle_ms

  @doc "How long after she has gone she stands on her platform again, unless the banner calls her before (ms)."
  def return_ms, do: @return_ms

  # The state: `called?`, the banner was used and is burnt until she has gone; `defeated`, who gets the credit from
  # her defeat until she has gone (nil before it).
  @start %{called?: false, defeated: nil}

  @impl true
  def on_load(ctx) do
    # In place of the captured one, who would die.
    {for(%{guid: guid} <- Context.creatures(ctx, @kala), do: {:despawn, guid}) ++
       [stand(), banner(@whole)], @start}
  end

  defp stand do
    {:spawn, @kala, @place,
     %{
       tag: :kala,
       yaw: @yaw,
       keep_height: true,
       experience: false,
       yields_at: 1
     }}
  end

  @impl true
  def on_activate(%{guid: player}, %{creature_id: @banner}, _kind, ctx) do
    if state(ctx) == @start and at_the_step?(Context.quest_log(ctx, player)),
      do: called(kala(ctx), ctx),
      else: :ok
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  defp called(%{in_combat?: true}, _ctx), do: :ok

  defp called(kala, ctx) do
    here = if kala == nil, do: [{:cancel_timer, :return}, stand()], else: []
    lines = for {ms, text_id} <- @challenge, do: {:timer, {:line, text_id}, ms}

    scene = [
      {:timer, :fire, @fire_ms},
      {:timer, :come_down, @come_down_ms},
      {:timer, :idle, @idle_ms}
    ]

    {here ++ offered(false, ctx) ++ lines ++ scene, %{@start | called?: true}}
  end

  # The hit that would have killed her.
  @impl true
  def on_unit_yield(%{guid: guid, creature_id: @kala, credited: players}, _attacker, ctx) do
    if guid in Context.spawned(ctx, :kala) do
      {scene_over() ++
         credit(players, @defeat) ++
         [say(@surprised), {:timer, :whole, @whole_ms}, {:timer, :walk, @walk_ms}],
       %{state(ctx) | defeated: players}}
    else
      :ok
    end
  end

  def on_unit_yield(_unit, _attacker, _ctx), do: :ok

  # A fight with her is over (`Fight`). The one she gives up in says so too, a moment before `on_unit_yield`, so what
  # it was is looked at after that.
  @impl true
  def on_signal(:fight_over, _data, _ctx), do: [{:timer, :fight_over, @fight_over_ms}]

  # Who comes to the pole of a burnt banner (`Flag`) is not offered it either.
  def on_signal(:near_banner, %{player: player, banner: banner}, ctx),
    do: if(state(ctx).called?, do: [in_use(player, banner, true)], else: :ok)

  # (another script's: every map script of the world hears them)
  def on_signal(_name, _data, _ctx), do: :ok

  @impl true
  def on_timer({:line, text_id}, _data, ctx), do: unless_fighting(ctx, speak(text_id))
  def on_timer(:fire, _data, _ctx), do: [banner(@burnt)]

  def on_timer(:come_down, _data, ctx),
    do: unless_fighting(ctx, [{:move_to, {:spawned, :kala}, @foot, @walk_speed}])

  def on_timer(:idle, _data, ctx),
    do: if(fighting?(ctx), do: [{:timer, :idle, @idle_ms}], else: gone(ctx))

  def on_timer(:whole, _data, _ctx), do: [{:set_health, {:spawned, :kala}, {:pct, 100}}]

  def on_timer(:walk, _data, ctx) do
    case kala(ctx) do
      %{position: at} ->
        ms = round(Context.distance(at, @foot) / @walk_speed * 1000)
        [{:move_to, {:spawned, :kala}, @foot, @walk_speed}, {:timer, :give, ms + @give_ms}]

      nil ->
        gone(ctx)
    end
  end

  def on_timer(:give, _data, ctx) do
    players = state(ctx).defeated || []
    near = for p <- players, %{position: at} <- [Context.player(ctx, p)], do: at
    face = for at <- Enum.take(near, 1), do: {:face, {:spawned, :kala}, at}
    face ++ speak(@gives_sword) ++ credit(players, @listen) ++ [{:timer, :leave, @leave_ms}]
  end

  def on_timer(:leave, _data, _ctx),
    do: [{:move_to, {:spawned, :kala}, @away, @walk_speed}, {:timer, :gone, @gone_ms}]

  def on_timer(:gone, _data, ctx), do: gone(ctx)

  # Nobody won: she goes, and the flag is whole again.
  def on_timer(:fight_over, _data, ctx),
    do: if(state(ctx).defeated != nil or fighting?(ctx), do: :ok, else: gone(ctx))

  def on_timer(:return, _data, ctx), do: if(kala(ctx) == nil, do: [stand()], else: :ok)
  def on_timer(_name, _data, _ctx), do: :ok

  defp gone(ctx) do
    {scene_over() ++
       [{:despawn, {:spawned, :kala}}, banner(@whole)] ++
       offered(true, ctx) ++ [{:timer, :return, @return_ms}], @start}
  end

  # What the banner's scene has left to do; a banner in flames burns down all the same.
  defp scene_over do
    names = for({_ms, text_id} <- @challenge, do: {:line, text_id}) ++ [:come_down, :idle]
    for name <- names, do: {:cancel_timer, name}
  end

  defp unless_fighting(ctx, actions), do: if(fighting?(ctx), do: :ok, else: actions)
  defp fighting?(ctx), do: match?(%{in_combat?: true}, kala(ctx))

  defp kala(ctx) do
    Enum.find_value(Context.spawned(ctx, :kala), fn guid ->
      with %{alive?: true} = unit <- Context.creature(ctx, guid), do: unit, else: (_ -> nil)
    end)
  end

  defp credit(players, objectives),
    do: for(player <- players, id <- objectives, do: {:advance_objective, player, id, 1})

  defp speak(text_id),
    do: [{:visual_effect, {:spawned, :kala}, @gesture, @say_range}, say(text_id)]

  defp say(text_id), do: {:say, {:spawned, :kala}, {:text_id, text_id}}
  defp banner(look), do: {:keep_stand_state, {:creature_id, @banner}, look}

  # The client takes the mark, the highlight and the prompt off a unit in use. Told to everybody whose client can know
  # the banner; `Flag` says who comes later.
  defp offered(offered?, ctx) do
    for %{guid: banner, position: at} <- Context.creatures(ctx, @banner),
        %{guid: player, position: position} <- Context.players(ctx),
        Context.distance(position, at) <= CreatureView.forget_range(),
        do: in_use(player, banner, not offered?)
  end

  defp in_use(player, banner, in_use?),
    do: {:packet, player, %ServerUnitInUse{unit_id: banner, in_use: in_use?}}

  defp at_the_step?(%QuestLog{} = log),
    do: Enum.any?(@steps, fn {quest, index} -> QuestLog.objective_active?(log, quest, index) end)

  defp at_the_step?(_log), do: false

  defmodule Fight do
    @moduledoc "Tells `BezgelorWorld.Scripts.DeathbringerKala` that a fight with her is over with nobody left in it."
    use BezgelorWorld.Script, creature: 28_167

    @impl true
    def on_evade(_ctx), do: [{:signal, :map, :fight_over, nil}]
  end

  defmodule Flag do
    @moduledoc "Tells `BezgelorWorld.Scripts.DeathbringerKala` who comes to the Banner of Trials."
    use BezgelorWorld.Script, creature: 58_529, range: 60.0

    @impl true
    def on_enter_range(%{guid: player}, ctx),
      do: [{:signal, :map, :near_banner, %{player: player, banner: owner(ctx).guid}}]
  end
end

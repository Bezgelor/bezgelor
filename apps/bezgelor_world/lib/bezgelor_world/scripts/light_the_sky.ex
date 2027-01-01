defmodule BezgelorWorld.Scripts.LightTheSky do
  @moduledoc """
  "Light the Sky" (Quest2 6181, Exile, and its Dominion twin 6518; Farside, the ships of Fatalis Fields; GitHub #3901):
  "Hop in one, chase him down, and blast him out of the sky". As four recordings of the retail quest show it
  ([smiley](https://www.youtube.com/watch?v=hQAoL32hfV0&t=861), [Kaos Sverige,
  2015](https://www.youtube.com/watch?v=utqLhp-9PjI&t=457), [Kirsti,
  2015](https://www.youtube.com/watch?v=BLIwDKDgPAk&t=96), [MMORPG Life, 2014](https://www.youtube.com/watch?v=1cH0q-cNA1I)); docs/design/designed-values.md, "Light the Sky".

    * **Vlogg gets away.** As the player comes to the ships and has done "On the Run" (6180, 6517), Vicious Vlogg's Ship
      (Creature2 27759) takes off beside them along the client's Spline2 7889.
    * **Taking the quest is boarding.** The ship that gives it (28239) goes from the player's view, and they are in one
      (27757, `vehicle_routes.json`) already in the air, on Spline2 7892. Spigo calls. Vlogg's Ship flies ahead of
      them on Spline2 7893, about as fast.
    * **The rocket** (Spell4 32565) is the one button of the ride's bar (`Zone.Mounts.vehicle_bar/1`). Its RavelSignal is
      retail's script's count: each rocket that reaches the ship is one of the six of QuestObjective 9467 (10116),
      whatever its damage. Vlogg speaks at the first, the third, the fifth and the sixth. The ship loses health and keeps
      the last point of it, burns, and flies on to the end of its way.
      The packets name the starship as its caster (`Zone.Mounts.shown_as/1`): the client has the rockets leave from it.
    * **The end.** The rider is set down beside the start and Spigo calls again; the wreck and Vlogg are there from
      the last hit on, by the client's own gates (Prerequisites 10463 and 10301, `Zone.VisibilityGates`).

  Designed: Vlogg's Ship is its rider's alone, as is the going of the ship that gives the quest; who comes down with the
  step open keeps their hits, sees that ship again and flies again by talking to it (the client has its answer to an
  unfinished quest: texts 542781 and 543040).
  """
  use BezgelorWorld.Script, map: [1421], objectives: [9467, 10_116]

  alias BezgelorProtocol.Packets.World.ServerSpellVisualListAdd
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.VehicleRoutes

  # Quest => its step "Shoot down Vicious Vlogg's ship".
  @steps %{6181 => 9467, 6518 => 10_116}
  @quests Map.keys(@steps)
  @hits 6
  # "On the Run", each faction's.
  @before [6180, 6517]
  @accepted 1
  @achieved 2

  @giver 28_239
  # Within the reach of the client's dialog, with some slack: who took the quest elsewhere (a shared one) boards here.
  @giver_range 30.0
  # "Chase Vicious Vlogg", the last step of "On the Run", counts within 44 m of its marker, 15 m from that ship.
  @chase_range 65.0
  @starship 27_757
  @vlogg 27_759

  @chase 7893
  # The first travelled node of the chase, 187 m ahead of where the rider starts (the Kaos recording has the distance).
  @chase_from {3329.0, -618.0, -6032.0}
  # His pace along it, m/s from ms after the start: that of the nodes' own times (60 m/s, 80 on the stretch over the open
  # field), slowed as the Kaos recording has it: with it he keeps 66 to 215 m ahead, the rocket's range.
  @chase_pace [{0, 59.5}, {1_360, 51.0}, {31_320, 59.9}, {32_950, 68.0}, {38_620, 51.1}]
  @chase_ms 81_700

  @take_off 7889
  @take_off_from {3624.0, -735.1, -6045.0}
  # By its nodes' own times.
  @take_off_ms 13_800

  # Metres a second (Spell4Missile 32565).
  @rocket_speed 90.0
  # The ship burns from the fourth hit on in two recordings, the third and the sixth in one each: the fourth.
  @burns_at 4
  # Black smoke behind the ship and flames at its engines: VisualEffect rows on this model's own points (21 to 24), which
  # no spell names, in one run of ids with the rocket's crosshair (14238) and the arrow over the ship (14249). Chosen by
  # their look beside the recordings. They last until the ship is gone.
  @fire [14_006, 14_010, 14_012, 14_013]
  # A ship that is to burn from its start: the rider's client has to have it first.
  @burns_after_ms 1_500

  @spigo 27_647
  @vlogg_speaks 28_105
  # The StandState that holds an Emotes row's animation, and the row of State_Wounded_Ground_02.
  @emote_state 7
  @wounded 99
  @target_him 254_764
  @nice_shooting 256_956
  @lines %{1 => 256_710, 3 => 256_724, 5 => 256_725, 6 => 256_939}

  # From the end of the spline: the rider gets off after 0.5 s, and Spigo calls 1.3 s later.
  @last_call_ms 1_800
  @look_again_ms 500

  @passive %{
    passive: true,
    never_fights: true,
    stationary: true,
    no_loot: true,
    no_experience: true
  }

  defmodule Rocket do
    @moduledoc "The rocket of `BezgelorWorld.Scripts.LightTheSky` (Spell4 32565): tells the map's script whom it goes to."
    use BezgelorWorld.Script, spell: 32_565

    @impl true
    def on_cast(player, _rocket, targets, _ctx), do: [{:signal, :map, :rocket, {player, targets}}]
  end

  @doc "Vlogg's pace along Spline2 7893: `{ms from the start, m/s}`."
  def chase_pace, do: @chase_pace

  # Vlogg is down on his hands and knees beside the wreck (B smiley and Kirsti).
  @impl true
  def on_load(_ctx), do: [{:stand_state, {:creature_id, @vlogg_speaks}, @emote_state, @wounded, :held}]

  # -- the quests

  @impl true
  def on_quest_state_change(%{guid: player}, quest, @achieved, @accepted, ctx)
      when quest in @before do
    if beside_the_ships?(ctx, player, @chase_range), do: take_off(player), else: :ok
  end

  def on_quest_state_change(%{guid: player}, quest, @accepted, old, ctx)
      when quest in @quests and old != @accepted do
    if beside_the_ships?(ctx, player, @giver_range), do: board(ctx, player), else: :ok
  end

  # (dropped, or handed in: the ship stands there for them again)
  def on_quest_state_change(%{guid: player}, quest, new, _old, ctx)
      when quest in @quests and new not in [@accepted, @achieved],
      do: show_giver(ctx, player)

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  # Who came down with the step open flies again from the ship that gave it.
  @impl true
  def on_activate(%{guid: player}, %{creature_id: @giver}, _kind, ctx) do
    if step_open(ctx, player), do: board(ctx, player), else: :ok
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_add_to_map(%{type: :player, guid: player}, ctx) do
    if on_the_quest?(ctx, player) and step_open(ctx, player) == nil,
      do: hide_giver(ctx, player),
      else: :ok
  end

  def on_add_to_map(_unit, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, guid: player}, _ctx),
    do:
      for({ms, _speed} <- @chase_pace, ms > 0, do: {:cancel_timer, {:pace, player, ms}}) ++
        [
          {:cancel_timer, {:over, player}},
          {:cancel_timer, {:gone, player}},
          {:cancel_timer, {:left, player}},
          {:despawn, chased(player)},
          {:despawn, leaving(player)}
        ]

  def on_remove_from_map(_unit, _ctx), do: :ok

  # -- the rockets

  @impl true
  def on_signal(:rocket, {player, targets}, ctx) do
    with @starship <- Context.riding(ctx, player),
         [ship] <- Context.spawned(ctx, {:chased, player}),
         true <- ship in targets,
         %{position: from} <- Context.player(ctx, player),
         %{position: to} <- Context.creature(ctx, ship) do
      # (each its own timer: a second one is fired while the first is on its way)
      [
        {:timer, {:hit, player, make_ref()},
         round(Context.distance(from, to) / @rocket_speed * 1_000), player}
      ]
    else
      _ -> :ok
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  @impl true
  def on_timer({:hit, _player, _ref}, player, ctx) do
    with quest when is_integer(quest) <- step_open(ctx, player),
         [_ship] <- Context.spawned(ctx, {:chased, player}) do
      hits = done(ctx, player, quest) + 1

      [{:advance_objective, player, @steps[quest], 1}] ++
        call(player, @vlogg_speaks, @lines[hits]) ++
        if(hits == @burns_at, do: burn(ctx, player), else: [])
    else
      _ -> :ok
    end
  end

  def on_timer({:pace, _player, _ms}, {player, speed}, _ctx),
    do: [{:follow_spline, chased(player), @chase, speed}]

  def on_timer({:burn, _}, player, ctx), do: burn(ctx, player)

  # Vlogg's Ship is at the end of its way.
  def on_timer({:gone, _}, player, _ctx), do: [{:despawn, chased(player)}]
  def on_timer({:left, _}, player, _ctx), do: [{:despawn, leaving(player)}]

  def on_timer({:over, _} = timer, player, ctx) do
    cond do
      # (the clock of the connection that flies them can be behind)
      Context.riding(ctx, player) == @starship ->
        [{:timer, timer, @look_again_ms, player}]

      step_open(ctx, player) ->
        [{:despawn, chased(player)} | show_giver(ctx, player)]

      on_the_quest?(ctx, player) ->
        [{:despawn, chased(player)} | call(player, @spigo, @nice_shooting)]

      # (dropped on the way)
      true ->
        [{:despawn, chased(player)}]
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # -- helpers

  defp board(ctx, player) do
    with %{alive?: true} <- Context.player(ctx, player),
         nil <- Context.riding(ctx, player),
         nil <- Context.seated_in(ctx, player),
         [] <- Context.spawned(ctx, {:chased, player}),
         ms when is_integer(ms) <- ride_ms() do
      quest = Enum.find(@quests, &(Context.quest_state(ctx, player, &1) == @accepted))

      [
        {:ride_route, player, @starship},
        {:spawn, @vlogg, @chase_from, ship(player, {:chased, player})},
        {:set_flags, chased(player), @passive},
        {:timer, {:gone, player}, @chase_ms, player},
        {:timer, {:over, player}, ms + @last_call_ms, player}
      ] ++
        pace(player) ++
        if(quest && done(ctx, player, quest) >= @burns_at,
          do: [{:timer, {:burn, player}, @burns_after_ms, player}],
          else: []
        ) ++
        call(player, @spigo, @target_him) ++ hide_giver(ctx, player)
    else
      _ -> :ok
    end
  end

  defp take_off(player),
    do: [
      {:spawn, @vlogg, @take_off_from, ship(player, {:leaving, player})},
      {:set_flags, leaving(player), Map.put(@passive, :invulnerable, true)},
      {:follow_spline, leaving(player), @take_off, -1},
      {:timer, {:left, player}, @take_off_ms, player}
    ]

  # (up to 215 m ahead of its rider: past the range other units are seen from)
  # `birth`: the arrow over it is an effect the client plays as the unit is born (Creature2Action, set 3394).
  defp ship(player, tag),
    do: %{
      tag: tag,
      only_for: player,
      keep_height: true,
      far_view: true,
      undying: true,
      birth: true
    }

  defp pace(player) do
    [{0, speed} | later] = @chase_pace

    [
      {:follow_spline, chased(player), @chase, speed}
      | for({ms, speed} <- later, do: {:timer, {:pace, player, ms}, ms, {player, speed}})
    ]
  end

  defp chased(player), do: {:spawned, {:chased, player}}
  defp leaving(player), do: {:spawned, {:leaving, player}}

  # (only its rider has the ship)
  defp burn(ctx, player) do
    effects =
      for guid <- Context.spawned(ctx, {:chased, player}),
          effect <- @fire,
          do: %{
            effect_id: :erlang.phash2({guid, effect}),
            unit_id: guid,
            visual_effect_id: effect
          }

    if effects == [],
      do: [],
      else: [{:packet, player, %ServerSpellVisualListAdd{effects: effects}}]
  end

  defp call(_player, _speaker, nil), do: []
  defp call(player, speaker, text), do: [{:talking_head, player, {:text, text, speaker}}]

  # How long the starship flies.
  defp ride_ms do
    case VehicleRoutes.taken_in_air(1421, @starship) do
      %{splines: [spline]} -> round(spline.cycle_ms)
      _ -> nil
    end
  end

  # The quest whose step is open for the player, or nil.
  defp step_open(ctx, player),
    do:
      Enum.find(
        @quests,
        &(Context.quest_state(ctx, player, &1) == @accepted and done(ctx, player, &1) < @hits)
      )

  defp done(ctx, player, quest),
    do: List.first(Context.quest_objectives(ctx, player, quest) || []) || 0

  defp on_the_quest?(ctx, player),
    do: Enum.any?(@quests, &(Context.quest_state(ctx, player, &1) in [@accepted, @achieved]))

  defp beside_the_ships?(ctx, player, range) do
    with %{position: at} <- Context.player(ctx, player),
         do:
           Enum.any?(
             Context.creatures(ctx, @giver),
             &(Context.distance(&1.position, at) <= range)
           )
  end

  defp hide_giver(ctx, player),
    do: for(%{guid: giver} <- Context.creatures(ctx, @giver), do: {:hide_from, player, giver})

  defp show_giver(ctx, player),
    do:
      for(
        %{guid: giver} <- Context.creatures(ctx, @giver),
        Context.hidden_from?(ctx, player, giver),
        do: {:show_to, player, giver}
      )
end

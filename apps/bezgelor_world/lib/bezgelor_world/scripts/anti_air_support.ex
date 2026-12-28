defmodule BezgelorWorld.Scripts.AntiAirSupport do
  @moduledoc """
  "Anti-Air Support" (Quest2 4761, Galeras, on the wall of Kriton's Command Post) and the strike that leads to it, as two
  recordings of the live game show them ([Last Second Support, 2016](https://www.youtube.com/watch?v=9thTkJVQ2wQ), 3:00
  to 3:26; [Questing, 2016 to 2018](https://www.youtube.com/watch?v=YF28O2IInvY), 10:54 to 11:23;
  docs/design/designed-values.md, Quests).

  1. A player on the step "Help Daniel Bronson" (QuestObjective 6575 of 4759) comes up the ramp: a Dominion mortar takes
     aim at him (`Strike`). The shell lands, an Exile Sniper shouts, and the step is done. That he stands at the console
     before and lies beside it after is the client's own (the animation priorities of Creature2 19654, by the quest log).
  2. The Automated Targeting Console is armed (6605): the small panel says that the cannon is online, and two seconds
     later the hidden step 7821 is done, which achieves the quest.
  3. The cannon. The client's rows give one to each state of the quest: 21012 ("Before") until the quest is achieved and
     22308 ("After") from then on (`BezgelorWorld.Zone.VisibilityGates`). The later one fires at the two Crimson
     Attackships (20431) that fly past all day (`Attackship`). All of it carries the client's prerequisite 6820 (4761
     achieved or completed), so a player who has not armed the console sees the ships pass unharmed.
  """
  use BezgelorWorld.Script, map: 51, objectives: [7821]

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Script.Context

  @quest 4761
  @accepted 1
  @armed 0
  @hidden_step 7821

  @online_text 184_383
  @panel_ms 5_000
  # From the end of the use to the old cannon's going, in both recordings.
  @online_ms 2_000
  # How long the cannon stays with a ship after a shot at it: until the next, a second later.
  @aim_ms 1_500

  @impl true
  def on_load(_ctx), do: {[], %{aim: nil}}

  @impl true
  def on_objective_update(%{guid: player}, @quest, @armed, progress, _ctx) when progress > 0 do
    [
      {:packet, player,
       ServerStoryPanelCustomShow.new(:default, @online_text, duration_ms: @panel_ms)},
      {:timer, {:online, player}, @online_ms}
    ]
  end

  def on_objective_update(_player, _quest, _index, _progress, _ctx), do: :ok

  # Who left between the two steps finds the quest achieved soon after coming back.
  @impl true
  def on_add_to_map(%{type: :player, guid: player}, ctx) do
    if between?(ctx, player), do: [{:timer, {:online, player}, @online_ms}], else: :ok
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  @impl true
  def on_timer({:online, player}, _data, ctx) do
    if between?(ctx, player), do: [{:advance_objective, player, @hidden_step, 1}], else: :ok
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # The two ships can come past together: the cannon has one of them in its sights at a time, the one it fired at last.
  @impl true
  def on_signal(:aim, {ship, n}, %{now: now} = ctx) do
    case state(ctx).aim do
      {other, until} when other != ship and until > now -> :ok
      _ -> {[{:signal, {:creature, ship}, :fire, n}], %{aim: {ship, now + @aim_ms}}}
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  defp between?(ctx, player) do
    Context.quest_state(ctx, player, @quest) == @accepted and
      match?([armed, 0 | _] when armed > 0, Context.quest_objectives(ctx, player, @quest))
  end

  defmodule Strike do
    @moduledoc """
    The mortar strike on Daniel Bronson (Creature2 19654): Spell4 38231 "Q4759 - Crimson Legion Mortar", whose circle of
    10 m fills in 3.27 s, cast by Creature2 35698 of the same name, the only unit the spell may be cast at, on the place
    where he stands. The circle is a real one: who stays in it is hurt.

    One shell falls at a time. Who comes up while it is in the air has the step done by it as well.
    """
    use BezgelorWorld.Script, creature: 19_654, range: 12.0

    alias BezgelorWorld.Script.Context

    @quest 4759
    @accepted 1
    # "Help Daniel Bronson": the third step, after the talks with Kit Brinny and Matthias Black are over.
    @before [0, 1]
    @index 2
    @step 6575

    @mortar 35_698
    @shell 38_231
    @fall_ms 3_265
    # The shell clears its own caster away a moment after the hit; this is for one that did not.
    @clear_ms 2_000

    @sniper 18_703
    @sniper_range 40.0
    @incoming 165_401

    @impl true
    def on_load(_ctx), do: {[], %{under_fire: MapSet.new()}}

    @impl true
    def on_enter_range(%{type: :player, guid: player}, ctx) do
      under_fire = state(ctx).under_fire

      cond do
        not open?(ctx, player) ->
          :ok

        MapSet.size(under_fire) > 0 ->
          {[], %{under_fire: MapSet.put(under_fire, player)}}

        true ->
          {shell(), %{under_fire: MapSet.new([player])}}
      end
    end

    def on_enter_range(_entity, _ctx), do: :ok

    @impl true
    def on_timer(:hit, _data, ctx) do
      done =
        for player <- state(ctx).under_fire,
            match?(%{alive?: true}, Context.player(ctx, player)),
            open?(ctx, player),
            do: {:advance_objective, player, @step, 1}

      {shout(ctx) ++ done ++ [{:timer, :clear, @clear_ms}], %{under_fire: MapSet.new()}}
    end

    def on_timer(:clear, _data, ctx) do
      if Context.spawned(ctx, :mortar) == [], do: :ok, else: [{:despawn, {:spawned, :mortar}}]
    end

    def on_timer(_name, _data, _ctx), do: :ok

    defp shell do
      [
        {:cancel_timer, :clear},
        {:spawn, @mortar, :self, tag: :mortar},
        {:set_flags, {:spawned, :mortar},
         %{passive: true, stationary: true, invulnerable: true, untargetable: true}},
        {:cast, {:spawned, :mortar}, @shell, {:spawned, :mortar}},
        {:timer, :hit, @fall_ms}
      ]
    end

    # The sniper nearest to him.
    defp shout(ctx) do
      %{position: {x, _y, z} = here} = Context.owner(ctx)

      snipers =
        for guid <- Context.placed_at(ctx, @sniper, {x, z}, @sniper_range),
            %{alive?: true} = sniper <- [Context.creature(ctx, guid)],
            do: {Context.distance(sniper.position, here), guid}

      case Enum.sort(snipers) do
        [{_away, sniper} | _] -> [{:say, sniper, {:text_id, @incoming}}]
        [] -> []
      end
    end

    defp open?(ctx, player) do
      with @accepted <- Context.quest_state(ctx, player, @quest),
           [_ | _] = progress <- Context.quest_objectives(ctx, player, @quest) do
        Enum.all?(@before, &(Enum.at(progress, &1, 0) > 0)) and Enum.at(progress, @index, 0) == 0
      else
        _ -> false
      end
    end
  end

  defmodule Attackship do
    @moduledoc """
    A Crimson Attackship (Creature2 20431) on its round of about 32 s (client Spline2 5845 and 5846). One node of each
    spline has an event (Spline2Node `eventId` 1), some seconds before the ship comes to Kriton's Command Post: from
    there on the cannon has it in its sights, unless it is busy with the other one. It fires once a second, turning after
    the ship (Spell4 28712 "Q4761 - Flak", a muzzle animation of 999 ms), and the ship burns until it is away.

    The ship fires as well, along the barrels of its two guns: VisualEffect 11570 and 11571 (3,996 ms, one for each gun), for
    everybody, whether they have done the quest or not. They stop two seconds after the ship has passed on the recording, so
    they start a second after the mark.

    The flames (VisualEffect 11606 to 11608, 8 s) and the burst of the flak at the ship (10973) have the quest's own
    prerequisite. No spell of the last client names these rows or those of the guns; that they are what the recording shows
    is our reading. The cannon, the flames and the bursts rest while nobody near has done the quest; the ships and their
    guns are there for everybody.
    """
    use BezgelorWorld.Script, creature: 20_431

    alias BezgelorProtocol.Packets.World.ServerSpellVisualListAdd
    alias BezgelorWorld.Script.Context

    @quest 4761
    # Achieved, completed (prerequisite 6820).
    @done [2, 3]

    @cannon 22_308
    @cannon_at {4598.11, -793.98, -2470.09}
    @flak 28_712
    @event 1
    @shots 6
    @first_shot_ms 200
    @shot_ms 1_000

    # The cannon turns after the ship from each shot on, and has done so well before the next.
    @turn_ms 700

    @guns [11_570, 11_571]
    @guns_ms 1_000

    @flames [11_606, 11_607, 11_608]
    @burst 10_973

    # Who is farther from the cannon neither sees nor hears it.
    @sight 400.0
    # A ship without a route (a zone without the client's splines) is looked at again.
    @look_ms 5_000

    @impl true
    def on_load(_ctx) do
      {[{:timer, :look, 0}], %{lit: []}}
    end

    # The time of the next pass is read from the ship's place on its way each round: a timer kept on its own would
    # drift from it.
    @impl true
    def on_timer(:look, _data, %{owner: ship} = ctx) do
      case Context.route_event_in(ctx, ship, @event) do
        ms when is_integer(ms) -> [{:timer, :in_sight, ms}]
        nil -> [{:timer, :look, @look_ms}]
      end
    end

    def on_timer(:in_sight, _data, ctx) do
      shots = for n <- 1..@shots, do: {:timer, {:shot, n}, @first_shot_ms + (n - 1) * @shot_ms}
      look = {:timer, :look, @first_shot_ms + @shots * @shot_ms}
      near = near(ctx)
      {flames, lit} = burn(ctx, watchers(ctx, near), [])
      {show(near) ++ flames ++ shots ++ [{:timer, :guns, @guns_ms}, look], %{lit: lit}}
    end

    # (the cannon may be busy with the other ship: the map's script says)
    def on_timer({:shot, n}, _data, %{owner: ship} = ctx) do
      near = near(ctx)

      case watchers(ctx, near) do
        [] ->
          show(near)

        watchers ->
          {flames, lit} = burn(ctx, watchers, state(ctx).lit)
          {show(near) ++ flames ++ [{:signal, :map, :aim, {ship, n}}], %{lit: lit}}
      end
    end

    def on_timer(:guns, _data, %{owner: ship} = ctx),
      do: effects(ctx, Enum.filter(near(ctx), &Context.sees?(ctx, &1, ship)), @guns, 0)

    def on_timer(_name, _data, _ctx), do: :ok

    @impl true
    def on_signal(:fire, n, %{owner: ship} = ctx) do
      for cannon <- Enum.take(cannon(ctx), 1),
          action <-
            turn(ctx, cannon) ++
              [{:cast, cannon, @flak, ship} | effects(ctx, state(ctx).lit, [@burst], n)],
          do: action
    end

    def on_signal(_name, _data, _ctx), do: :ok

    # Level, as it stands on its mount: a cast alone turns a creature for the server only. (Before the cast, which counts
    # it as turned.)
    defp turn(%{owner: ship} = ctx, cannon) do
      {_x, y, _z} = @cannon_at
      %{position: {x, _y, z}} = Context.creature(ctx, ship)
      [{:face, cannon, {x, y, z}, @turn_ms}]
    end

    defp near(ctx),
      do: for(%{guid: p} <- Context.players_in_range(ctx, @cannon_at, @sight), do: p)

    defp watchers(ctx, near),
      do: Enum.filter(near, &(Context.quest_state(ctx, &1, @quest) in @done))

    defp cannon(ctx) do
      {x, _y, z} = @cannon_at
      Context.placed_at(ctx, @cannon, {x, z}, 1.0)
    end

    # The ship is sent to who stands still on the wall as well (`{:bring_in, ...}`), whoever they are.
    defp show([]), do: []
    defp show(_near), do: [{:bring_in, :self}]

    # The flames, once in a pass for each player: an effect on a unit the client does not have is lost, so who is sent the
    # ship only now sees it burn from the next shot on.
    defp burn(%{owner: ship} = ctx, watchers, lit) do
      new =
        for player <- watchers, player not in lit, Context.sees?(ctx, player, ship), do: player

      {effects(ctx, new, @flames, 0), new ++ lit}
    end

    # An effect the client still plays is not started again under the same handle, so each burst has its own.
    defp effects(%{owner: ship}, watchers, ids, n) do
      packet = %ServerSpellVisualListAdd{
        effects:
          for(
            id <- ids,
            do: %{
              effect_id: :erlang.phash2({ship, id, n}, 0x7FFFFFFE) + 1,
              unit_id: ship,
              visual_effect_id: id
            }
          )
      }

      for player <- watchers, do: {:packet, player, packet}
    end
  end
end

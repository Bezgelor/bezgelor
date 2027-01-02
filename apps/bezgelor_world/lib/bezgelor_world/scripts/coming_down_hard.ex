defmodule BezgelorWorld.Scripts.ComingDownHard do
  @moduledoc """
  "Coming Down Hard" (Quest2 5390, Dominion, Whitevale, Deadrock Prison; GitHub #1385, reports 454, 2415, 3420): "Use
  the Experimental Jet Pack to propel yourself towards the guard towers, then use the rocket launcher to help the guards
  quell the riot." The jetpacks did nothing and no launcher was given; the quest could be done by killing alone.

  What the client tables give (derived):

    * the jetpack: Creature2 45090, two captured, whose activate spell is the plain 1817 (2 s, "Attaching Jetpack"). The
      launch is Spell4 44234 "Jetpack Launch - From Ground - Whitevale T2 - Q5390": a ForcedMove of the caster to its
      target, 0.5 s after the cast, 3 s long, 45 m high. No table casts it;
    * where to: "Access the Watchtowers by using the Experimental Jetpack" (8079, optional) is a use of Creature2 45099
      "Jetpack Launch Target", on WorldLocation2 29677: the roof of the prison's middle tower, 85 m over the yard. The
      client shows that unit only while the step is open (prerequisite 18131), so once the step is done nothing can be
      cast at it;
    * the launcher: Spell4 44248 "Rocket Launcher - Q5390" (2 s cast, 5 s cooldown, 300 m, a circle of 10 m on the
      ground, the rocket lands 2 s after the shot). Its caster has to be within 25 m of a Watchtower (Creature2 47286,
      prerequisite 18125): ten of them are captured, two on each of five towers. What it hits gets Spell4 64913, a RavelSignal to retail's script and
      no damage. No table grants it;
    * "Falling Jetpack - Q5390" (44242): no falling damage while the player moves, 3.5 s.

  Ours (docs/design/designed-values.md, "Coming Down Hard"):

    * a player on the quest who has spoken to the guard (13932) and uses a jetpack flies to the roof: the launch's
      visuals, and the zone's own flight with the spell's time and height (`{:push, ..., flight: ...}`), so it does not
      need the target unit. On landing the step 8079 is done;
    * that puts the launcher on the quest tracker (`BezgelorWorld.Quest.Abilities`) for "Launch Rockets" (7977), and the
      inmates in a rocket's circle fall to the player who fired it (`BezgelorWorld.Scripts.ComingDownHard.Rocket`);
    * a player who leaves the roof gets 44242, and again for every further fall until they are on the ground, so the
      way down costs no health, also by way of the floor 46 m below the roof (the tower's second Watchtower is there).

  Killing inmates by hand counts as before. Status: designed; not yet seen in a client.
  """
  use BezgelorWorld.Script, map: [51]

  alias BezgelorWorld.Script.Context

  @quest 5390
  # QuestState: accepted, and achieved.
  @on_quest [1, 2]
  @jetpack 45_090
  @access_watchtowers 8_079
  @launch 44_234
  @falling_jetpack 44_242

  # The launch's ForcedMove row: 0.5 s delay, 3 s, 45 m.
  @launch_delay_ms 500
  @flight %{ms: 3_000, height: 45.0}
  # The middle of the roof (45099's marker lies 2 m inside it), a hand's breadth over its surface at -858.85.
  @roof {1216.0, -858.6, 234.3}
  # Below this, or farther than this from its middle, the player is off the roof (its rim is at -863 to -866).
  @roof_floor -868.0
  @roof_radius 20.0
  # The ground at the tower's foot is at -927.5, the yard at -946. On the ground, or this far from the tower, the way
  # down is over.
  @ground -924.0
  @tower_radius 60.0
  @watch_ms 500
  # A fall: this many metres lower than `@watch_ms` before. The aura holds 3.5 s, less for a player who comes to stand, and
  # is given again in a longer fall and in the next one.
  @fall_m 1.5
  @aura_again_ms 2_500

  @impl true
  def on_activate(%{guid: player}, %{creature_id: @jetpack, guid: jetpack}, kind, ctx)
      when kind in [:activate, :plain] do
    if Context.quest_state(ctx, player, @quest) in @on_quest and spoken?(ctx, player) do
      [
        {:keep_used, player, jetpack},
        {:visual, player, @launch},
        {:timer, {:launch, player}, @launch_delay_ms}
      ]
    else
      :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer({:launch, player}, _data, ctx) do
    if alive?(ctx, player),
      do: [
        {:push, player, @roof, flight: @flight},
        {:timer, {:landed, player}, @flight.ms + @watch_ms}
      ],
      else: :ok
  end

  def on_timer({:landed, player}, _data, ctx) do
    if alive?(ctx, player) and on_roof?(ctx, player),
      do: [
        {:advance_objective, player, @access_watchtowers, 1},
        {:timer, {:roof, player}, @watch_ms}
      ],
      else: :ok
  end

  def on_timer({:roof, player}, _data, ctx) do
    cond do
      not alive?(ctx, player) -> :ok
      on_roof?(ctx, player) -> [{:timer, {:roof, player}, @watch_ms}]
      true -> [{:apply_aura, player, @falling_jetpack}, way_down(ctx, player, Context.now(ctx))]
    end
  end

  # `last_y`: the height at the last look; `given`: when the aura was last given.
  def on_timer({:way_down, player}, {last_y, given}, ctx) do
    now = Context.now(ctx)

    cond do
      not alive?(ctx, player) ->
        :ok

      on_roof?(ctx, player) ->
        [{:timer, {:roof, player}, @watch_ms}]

      not on_tower?(ctx, player) ->
        :ok

      last_y - height(ctx, player) >= @fall_m and
          (now - given >= @aura_again_ms or not Context.has_aura?(ctx, player, @falling_jetpack)) ->
        [{:apply_aura, player, @falling_jetpack}, way_down(ctx, player, now)]

      true ->
        [way_down(ctx, player, given)]
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # A player who comes back into the world on the tower (a new login) still has the way down before them.
  @impl true
  def on_add_to_map(%{type: :player, guid: player}, ctx) do
    cond do
      on_roof?(ctx, player) ->
        [{:timer, {:roof, player}, @watch_ms}]

      on_tower?(ctx, player) and Context.quest_state(ctx, player, @quest) in @on_quest ->
        [way_down(ctx, player, Context.now(ctx) - @aura_again_ms)]

      true ->
        :ok
    end
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  defp spoken?(ctx, player) do
    case Context.quest_objectives(ctx, player, @quest) do
      [talk | _] when is_integer(talk) and talk >= 1 -> true
      _ -> false
    end
  end

  defp alive?(ctx, player), do: match?(%{alive?: true}, Context.player(ctx, player))

  defp way_down(ctx, player, given),
    do: {:timer, {:way_down, player}, @watch_ms, {height(ctx, player), given}}

  defp height(ctx, player) do
    %{position: {_x, y, _z}} = Context.player(ctx, player)
    y
  end

  defp on_roof?(ctx, player), do: within?(ctx, player, @roof_floor, @roof_radius)
  defp on_tower?(ctx, player), do: within?(ctx, player, @ground, @tower_radius)

  defp within?(ctx, player, floor, radius) do
    with %{position: {x, y, z}} <- Context.player(ctx, player) do
      {rx, _ry, rz} = @roof
      y > floor and :math.sqrt((x - rx) ** 2 + (z - rz) ** 2) <= radius
    else
      _ -> false
    end
  end
end

defmodule BezgelorWorld.Scripts.ComingDownHard.Rocket do
  @moduledoc """
  The rocket launcher of "Coming Down Hard" (5390), Spell4 44248: the inmates in its circle when it is fired fall 2 s
  later, when the rocket lands (SpellPhase of 44248), to the player who fired it, so each counts for "Launch Rockets at
  Deadly Deadrock Inmate and Rioting Deadrock Inmate" (7977) as any kill of theirs does. The spell itself does no damage:
  its hit (64913) is a signal to retail's script. That a rocket kills is our reading of "blasting several of the
  deadliest inmates into smithereens" (docs/design/designed-values.md, "Coming Down Hard").

  The spell wants its caster within 25 m of a Watchtower (prerequisite 18125): `Spell.Caster` refuses the cast with the
  client's own message, also where the extracted spell table lacks that column. The shot asks again, as the player may
  have left the tower during the cast.
  """
  use BezgelorWorld.Script, spell: 44_248

  alias BezgelorWorld.Script.Context

  @quest 5390
  @accepted 1
  # TargetGroup 6203: Deadly Deadrock Inmate, Rioting Deadrock Inmate.
  @inmates [37_545, 37_546]
  @watchtower 47_286
  @tower_range 25.0
  @lands_ms 2_000
  # The spell runs in three phases, and this hears each: a shot is the first of them. Shorter than its 5 s cooldown.
  @one_shot_ms 4_000

  # `%{player => when they last fired}`
  @impl true
  def on_load(_ctx), do: {[], %{}}

  @impl true
  def on_cast(player, _spell4_id, hit, ctx) do
    now = Context.now(ctx)
    fired = Context.state(ctx) || %{}

    if now - Map.get(fired, player, now - @one_shot_ms) < @one_shot_ms or
         not at_watchtower?(ctx, player) do
      :ok
    else
      {[{:timer, {:lands, player}, @lands_ms, hit}], Map.put(fired, player, now)}
    end
  end

  defp at_watchtower?(ctx, player) do
    with %{position: position} <- Context.player(ctx, player) do
      ctx
      |> Context.creatures(@watchtower)
      |> Enum.any?(&(Context.distance(&1.position, position) <= @tower_range))
    else
      _ -> false
    end
  end

  @impl true
  def on_timer({:lands, player}, hit, ctx) do
    if Context.quest_state(ctx, player, @quest) == @accepted do
      for unit <- hit,
          %{creature_id: id, alive?: true, max_health: health} <- [Context.creature(ctx, unit)],
          id in @inmates,
          do: {:hurt, unit, health, player}
    else
      :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok
end

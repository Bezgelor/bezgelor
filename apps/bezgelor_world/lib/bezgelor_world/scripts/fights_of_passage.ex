defmodule BezgelorWorld.Scripts.FightsOfPassage do
  @moduledoc """
  The rite on the Bloodfire Altar in Deradune (public event 577), the step "Survive the Rite of Passage" (QuestObjective 7965) of
  the Dominion quest Fights of Passage (5420).

  The event's steps are the client table's (`public_event_definitions.json`): a countdown of 60 s, "Sacrifice the Warpig", "Kill
  Ekor", "Kill Galthaz", "Kill Teresh"; the next countdown begins at once. As six recordings of the live servers (2014 to 2017)
  show it:

    * the countdown over, the Sacrificial Warpig (23138, 1 health) runs from the foot of the stairs to the middle of the altar;
      its name is green on the way and yellow once it stands there;
    * a second after the sacrifice a red column takes the pig's body, and the Blood Orb (22996) rises out of it;
    * after a death the orb flies towards the next ancestor's urn and, 2.2 s after the death, casts Summon Spirit at it (Spell4
      29766, 5 s); then the ancestor stands before the urn, greets, and 5 s after it came it turns on the players: one at a time.
      Its body is gone a second after it fell;
    * from the sacrifice to the end the sky over the altar is red for who is there (Spell4 78309; by day: at night the client's
      sky of the rite is green);
    * as Teresh falls, everyone alive on the altar has survived the rite: the step is done, the blessing "Rite of Passage" (Spell4
      78242, 30 minutes) is on them, and Bloodshaman Sorkan calls ("You can return anytime to test your might and receive the
      blessing").

  Designed (no recording shows them; docs/design/designed-values.md, "Public events"): who comes in the middle joins the fight
  that is on, and who is dead as Teresh falls has not survived and takes part in the next rite.
  """
  use BezgelorWorld.Script, public_event: 577, objectives: [7965]

  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Quest.Relations
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.AdventureChain
  alias BezgelorWorld.Zone.PublicEvents

  @event 577
  @quest 5420
  @objective 7965

  @warpig 23_138
  @orb 22_996
  @urn 22_948

  # Faction2 of the pig on its way (green to the Dominion) and as the world capture has it in the middle (neutral), of the
  # ancestors (green to the Dominion), and "Hates Player".
  @led 608
  @offered 174
  @ancestral 170
  @hates_player 218

  @altar_zone 1174
  @red_sky 78_309
  @blessing 78_242
  @summon_spirit 29_766
  @honoured 649_345

  # The foot of the stairs is where the world capture holds the warpig (creature_spawns.json).
  @foot {-5674.268, -981.2174, -501.4494}
  @stair_top {-5674.2, -978.8, -491.5}
  @middle {-5674.2, -978.8, -467.2}
  # (what the pig looks at from the foot, at its own height: it does not tilt)
  @ahead {-5674.2, -981.2174, -467.2}
  # (read off two recordings by eye: the orb is about 5 m up before it comes down before the urn)
  @over_the_middle {-5674.2, -973.8, -467.2}

  # A body is gone this long after the death.
  @body_ms 1_400

  # The event's steps after the countdown.
  @steps [sacrifice: 2616, ekor: 2617, galthaz: 2618, teresh: 2619]

  # An ancestor: its greeting, where it stands (WorldLocation2 16642 to 16644) and where the orb hangs as it calls it (read
  # off a recording by eye, within 3 m).
  @ancestors %{
    ekor: %{
      creature: 22_944,
      line: 193_840,
      at: {-5661.8, -978.8, -465.9},
      orb: {-5666.1, -977.0, -461.7}
    },
    galthaz: %{
      creature: 22_945,
      line: 193_841,
      at: {-5685.6, -978.8, -468.4},
      orb: {-5680.0, -977.0, -462.7}
    },
    teresh: %{
      creature: 22_946,
      line: 193_842,
      at: {-5672.6, -978.8, -455.3},
      orb: {-5670.5, -977.0, -458.8}
    }
  }

  @impl true
  def on_load(_ctx) do
    # (Teresh's body, of the rite that has just ended)
    {[{:timer, :bodies, @body_ms}], %{step: nil, orb: nil}}
  end

  # A step of the rite opened.
  @impl true
  def on_objective_status(_objective_id, _count, ctx) do
    s = Context.state(ctx)

    open = Enum.find(@steps, fn {_, id} -> AdventureChain.status(ctx, @event, id) == :active end)

    case open do
      {step, _} when step != s.step -> open(step, %{s | step: step})
      _ -> :ok
    end
  end

  defp open(:sacrifice, s) do
    {[
       {:spawn, @warpig, @foot,
        %{tag: :pig, faction: @led, yaw: yaw(@foot, @middle), keep_height: true}},
       {:set_flags, {:spawned, :pig}, %{passive: true, stationary: true}},
       {:pose, {:spawned, :pig},
        [{0, @foot, @ahead}, {1_100, @stair_top, @middle}, {3_500, @middle, @middle}]},
       {:timer, :offer, 3_500}
     ], s}
  end

  # (Somebody has just died: the pig, whose blood the orb is made of, or the ancestor before.)
  defp open(ancestor, s) do
    %{orb: to} = @ancestors[ancestor]

    orb =
      if s.orb,
        do: [{:pose, {:spawned, :orb}, [{0, s.orb, to}, {2_200, to, to}], :still}],
        else: [{:timer, :sky, 500}, {:timer, :blood, 1_000}]

    {orb ++ [{:timer, :bodies, @body_ms}, {:timer, :summon, 2_200}], %{s | orb: to}}
  end

  # The pig stands in the middle.
  @impl true
  def on_timer(:offer, _data, _ctx), do: [{:set_faction, {:alive, {:spawned, :pig}}, @offered}]

  def on_timer(:blood, _data, ctx) do
    %{orb: to} = ancestor(ctx)

    [
      {:visual_effect, {:spawned, :pig}, red_column(), 100.0},
      {:spawn, @orb, @middle, %{tag: :orb, keep_height: true}},
      {:set_flags, {:spawned, :orb},
       %{passive: true, stationary: true, invulnerable: true, untargetable: true}},
      {:pose, {:spawned, :orb}, [{0, @middle, to}, {400, @over_the_middle, to}, {1_200, to, to}],
       :still}
    ]
  end

  def on_timer(:bodies, _data, ctx) do
    for id <- [@warpig | Enum.map(@ancestors, fn {_, a} -> a.creature end)],
        body <- Context.bodies(ctx, id),
        do: {:clear_corpse, body.guid}
  end

  # The orb hangs before the urn.
  def on_timer(:summon, _data, ctx) do
    %{at: at} = ancestor(ctx)
    urns = ctx |> Context.creatures(@urn) |> Enum.sort_by(&Context.distance(&1.position, at))

    for(
      %{guid: urn} <- Enum.take(urns, 1),
      do: {:cast, {:spawned, :orb}, @summon_spirit, urn, visual_only: true, visual_target: true}
    ) ++ [{:timer, :rise, 5_000}]
  end

  def on_timer(:rise, _data, ctx) do
    %{creature: creature, at: at} = ancestor(ctx)

    [
      {:spawn, creature, at,
       %{tag: :ancestor, faction: @ancestral, yaw: yaw(at, @middle), keep_height: true}},
      {:set_flags, {:alive, {:spawned, :ancestor}}, %{passive: true, stationary: true}},
      {:timer, :greet, 500},
      {:timer, :turn, 5_000}
    ]
  end

  def on_timer(:greet, _data, ctx),
    do: [{:say, {:alive, {:spawned, :ancestor}}, {:text_id, ancestor(ctx).line}}]

  # From here on it is an ordinary creature.
  def on_timer(:turn, _data, ctx) do
    [
      {:set_faction, {:alive, {:spawned, :ancestor}}, @hates_player},
      {:clear_flags, {:alive, {:spawned, :ancestor}}, [:passive, :stationary]},
      {:engage, {:alive, {:spawned, :ancestor}}, living(ctx)}
    ]
  end

  # (the spell's own condition, Prerequisite 36711, takes it off whoever leaves the altar's WorldZone)
  def on_timer(:sky, _data, ctx) do
    for(
      %{guid: guid, alive?: true} <- Context.players(ctx),
      Context.world_zone(ctx, guid) == @altar_zone and not Context.has_aura?(ctx, guid, @red_sky),
      do: {:apply_aura, guid, @red_sky}
    ) ++ [{:timer, :sky, 1_000}]
  end

  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_public_event_status(:success, ctx) do
    # Bloodshaman Sorkan, who takes the quest.
    [sorkan | _] = Relations.receivers(@quest)

    for guid <- living(ctx),
        action <- [
          {:advance_objective, guid, @objective, 1},
          {:apply_aura, guid, @blessing},
          {:talking_head, guid, {:text, @honoured, sorkan}}
        ],
        do: action
  end

  def on_public_event_status(_status, _ctx), do: :ok

  # The rite is over, or everyone has left it for the event's idle time.
  @impl true
  def on_unload(ctx) do
    for(tag <- [:pig, :orb, :ancestor], do: {:despawn, {:alive, {:spawned, tag}}}) ++
      for(
        %{guid: guid} <- Context.players(ctx),
        Context.has_aura?(ctx, guid, @red_sky),
        do: {:remove_aura, guid, @red_sky}
      )
  end

  defp red_column, do: Definitions.get(@event).script_effects["red_column"]

  defp ancestor(ctx), do: @ancestors[Context.state(ctx).step]

  # The players on the altar (the event's members) who are alive.
  defp living(ctx) do
    for {guid, _} <- PublicEvents.get(ctx.z).events[@event].members,
        match?(%{alive?: true}, Context.player(ctx, guid)),
        do: guid
  end

  # (a creature's forward is -z at yaw 0)
  defp yaw({x, _, z}, {to_x, _, to_z}), do: :math.atan2(x - to_x, z - to_z)
end

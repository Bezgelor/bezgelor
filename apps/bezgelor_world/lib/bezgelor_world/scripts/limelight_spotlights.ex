defmodule BezgelorWorld.Scripts.LimelightSpotlights do
  @moduledoc """
  The Department Spotlights (Creature2 39102, "Department Spotlight - Laser Sentry") that go round the Security Control
  Boards of Limelight (7689, Department YYZ aboard the Fist of Azrion) and of its Exile twin 8103 (the Widowmaker), four
  in each ship. "The spotlights are part of a targeting system tied to sentry guns in Department YYZ. The sentry guns will
  incinerate all targets with plasma bursts" (LocalizedText 460733). GitHub #4386: a light went over the player and
  nothing happened.

  Spell4 41267 "Q7689 Q8103 - Sentry Laser Fire" says what a light does:

    1. it casts for 1.5 s over its circle of 8 m (TelegraphDamage 2444), which the client draws;
    2. who is still in it is knocked down for 3 s and hurt: 30% of their health and 350 more, before armor (row 92497).
       That row asks for a player whose boards are not all hacked yet (prerequisite 22122: step 0 of 7689 is not
       complete);
    3. the light goes 2 s after (the DespawnUnit row is on the caster, so the light itself is the caster) and comes back
       after the respawn time of its rank.

  It stands still meanwhile and is red, as the lights of Crimson Isle are (the same model,
  `BezgelorWorld.Scripts.CrimsonIsleSentryLights`). Ours: docs/design/designed-values.md, Hazards.
  """
  use BezgelorWorld.Script, creature: [39_102]

  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Script.{Context, SpellRows}

  @fire 41_267
  # TelegraphDamage 2444.
  @reach 8.0
  # The DespawnUnit row of the spell: its delayTime.
  @gone_ms 2_000
  # Limelight of the Dominion and of the Exiles: one step each, the three boards.
  @quests [7689, 8103]

  # StandState Stand (white) and State0 (red).
  @white 0
  @red 3

  @impl true
  def on_load(_ctx), do: {[], %{spotted?: false}}

  # (looked at each tick, not `on_enter_range`: a light that comes back over a player catches them too)
  @impl true
  def update(_elapsed_ms, ctx) do
    with %{spotted?: false} <- state(ctx),
         %{alive?: true} = light <- Context.owner(ctx),
         {[_ | _], safe} <- in_light(ctx, light) do
      gone_ms = SpellRows.cast_ms(@fire) + @gone_ms

      {[
         {:pause_patrol, :self, gone_ms + 500},
         {:keep_stand_state, :self, @red},
         {:cast, :self, @fire, :self, spared: safe},
         {:timer, :gone, gone_ms}
       ], %{spotted?: true}}
    else
      _ -> :ok
    end
  end

  # (white once nobody sees it any more: so it comes back)
  @impl true
  def on_timer(:gone, _data, _ctx),
    do: {[{:leave, :self}, {:keep_stand_state, :self, @white}], %{spotted?: false}}

  def on_timer(_name, _data, _ctx), do: :ok

  # The players in the circle: {those it looks for, those whose boards are hacked}.
  defp in_light(ctx, light) do
    ctx
    |> Context.players_in_range(light.position, @reach)
    |> Enum.reject(& &1.arriving?)
    |> Enum.map(& &1.guid)
    |> Enum.split_with(&(not hacked?(ctx, &1)))
  end

  defp hacked?(ctx, guid) do
    case Context.quest_log(ctx, guid) do
      nil -> false
      log -> Enum.any?(@quests, &QuestLog.objective_complete?(log, &1, 0))
    end
  end
end

defmodule BezgelorWorld.Scripts.SnowblowerBoostZone do
  @moduledoc """
  The boost zones of Snowblower Stoppage (Quest2 10034 in Illium, 10035 in Thayd): a player who is in one has
  Spell4 83882 "In Flight Zone", whose buff says "You're in the boost zone! Jump into the sky!".

  Thayd's Jet Boost (83530, the first button of ActionBarShortcutSet 1646) can only be pressed under that spell
  (Prerequisite 40281, whose refusal says "Must be near Snowblowers", client text 741677), and nothing in the client's
  tables casts it: retail's server did. Illium's (80396) asks for no spell, but 83882 is named for both cities and its
  own condition for lasting (40283) names both quests, so it shows there too.

  The buff is on whenever both hold: the player is in the zone, and the quest's second step, the jumpstarts, is open.
  Either can come first (the first step, putting the suit on, can be done inside the zone; a login or a teleport can end
  there), so both are looked at on every tick of the zone (250 ms), for the players who have one of the two quests:
  Thayd's button is never without the buff where it should work. The dead get it when they stand again. It goes with
  the zone here, and with the step by its own condition.

  The zone is the one the boost's own rows ask for (37943 and 39804, `BezgelorWorld.Spell.Prerequisite`): Legion's Way
  and the zones inside it, and Fortune's Ground (docs/design/designed-values.md, "The boost of Snowblower Stoppage's
  suits").
  """
  use BezgelorWorld.Script, map: [22, 51]

  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Spell.Prerequisite

  @quests [10_034, 10_035]
  @in_flight_zone 83_882
  @quest_step 40_283
  @boost_zones [37_943, 39_804]

  @impl true
  def update(_elapsed_ms, ctx),
    do: Enum.flat_map(Context.players_on_quests(ctx, @quests), &look(&1, ctx))

  defp look(guid, ctx) do
    here = %{world_zone_id: Context.world_zone(ctx, guid)}
    inside? = Enum.any?(@boost_zones, &Prerequisite.met?(&1, here))

    case {inside?, Context.has_aura?(ctx, guid, @in_flight_zone)} do
      {false, true} ->
        [{:remove_aura, guid, @in_flight_zone}]

      {true, false} ->
        if jumpstarting?(ctx, guid) and match?(%{alive?: true}, Context.player(ctx, guid)),
          do: [{:apply_aura, guid, @in_flight_zone}],
          else: []

      _ ->
        []
    end
  end

  defp jumpstarting?(ctx, guid),
    do: Prerequisite.met?(@quest_step, %{quests: Context.quest_log(ctx, guid) || QuestLog.new()})
end

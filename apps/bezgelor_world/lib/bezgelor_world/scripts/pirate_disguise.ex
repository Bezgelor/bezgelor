defmodule BezgelorWorld.Scripts.PirateDisguise do
  @moduledoc """
  The Marauder disguise of "So, Ye Wanna Be a Pirate" (10587 Exile, 10592 Dominion). Ish'amel hands it over with the
  quest, to get an invitation in the Marauders' camp with (LocalizedText 760910, 762045), and says that it can be
  improved (760911, 762046).

  The client has the disguise as five spells, "Pirate Disguise - Player - Mordechai Returns - Stage 0" to
  "Stage 4" (Spell4 87488 to 87492): each a DisguiseOutfit and a ReputationModify that makes the Marauders of
  the camp (Faction2 797 Deadstar for an Exile, 437 Grimvoid for a Dominion) friends of its holder for as long as
  it lasts. No table says what casts them; two recordings of the Exile quest do (youtube d3ipZtLiIOY,
  2016-08-23, and 0PnJ8oTtf8Y, captured 2016-08-17):

    * stage 0 goes on the moment the quest is accepted (2:29 of the first);
    * each of the four pieces (Pantaloons, Gloves, Boots, Jacket) brings the next stage the moment it is picked
      up, in place of the one before, one icon among the buffs (4:40, 4:59, 5:08, 5:18; 0:18, 0:35, 1:03, 1:20 of the
      second);
    * the disguise stays on after the hand-in (6:16; 2:04), and on Palaver Point through "Walk Like a Pirate
      Day" (10588, 10593), whose Bouncer it is for.

  From the jacket on the tracker offers the costume (87513, the final stage with a cast time) as a quest
  ability (`BezgelorWorld.Quest.Abilities`); 87513 and 87492 are one stage here.

  Designed (docs/design/designed-values.md, "The Marauder disguise"), because no recording shows it: dropping
  the quest takes the disguise off (dropping the one after it does not); a player without it gets the stage their
  pieces call for with the next piece, on accepting the quest after, or at the next change of zone or subzone in these
  worlds (a login and a change of world are one) while one of the two quests is under way; after that nothing gives it
  back, and a login, a change of world or a wake at a Holo-Crypt takes it. Not ours but the client's: stages 1 to 3 end
  when their holder falls under a quarter of their health, so at death too (Spell4Aura
  `prerequisiteIdTargetPersistence` 13851); stage 0, stage 4 and the costume do not.

  Logs `[Disguise]`.
  """
  use BezgelorWorld.Script, map: [22, 51, 3519]

  require Logger

  alias BezgelorWorld.Script.Context

  # The quest that gives the disguise => the one after it, which still needs it.
  @quests %{10_587 => 10_588, 10_592 => 10_593}
  @givers Map.keys(@quests)
  @followers Map.values(@quests)
  @stages [87_488, 87_489, 87_490, 87_491, 87_492]
  @final 87_492
  # The costume put on again with the quest ability.
  @costume 87_513
  # The four pieces are the quest's first four objectives.
  @pieces 4

  @accepted 1
  @achieved 2
  @completed 3
  @under_way [@accepted, @achieved]

  @doc "The disguise for a player who has done `objectives` (progress by index) of the quest."
  @spec stage([non_neg_integer()] | nil) :: non_neg_integer()
  def stage(objectives) do
    done = (objectives || []) |> Enum.take(@pieces) |> Enum.count(&(&1 >= 1))
    Enum.at(@stages, done)
  end

  @impl true
  def on_quest_state_change(player, quest, @accepted, old, ctx)
      when quest in @givers and old not in @under_way,
      do: wear(player.guid, stage(Context.quest_objectives(ctx, player.guid, quest)), ctx)

  def on_quest_state_change(player, quest, @accepted, old, ctx)
      when quest in @followers and old not in @under_way,
      do: wear(player.guid, @final, ctx)

  # Dropped (or taken back by a GM). Handing it in leaves the disguise on.
  def on_quest_state_change(player, quest, new, old, ctx)
      when quest in @givers and new not in [@completed | @under_way] and old in @under_way,
      do: take_off(player.guid, nil, ctx)

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  @impl true
  def on_objective_update(player, quest, index, progress, ctx)
      when quest in @givers and index < @pieces and progress >= 1,
      do: wear(player.guid, stage(Context.quest_objectives(ctx, player.guid, quest)), ctx)

  def on_objective_update(_player, _quest, _index, _progress, _ctx), do: :ok

  # Every change of subzone comes here: only a player with no disguise on gets one.
  @impl true
  def on_enter_zone(player, _world_zone_id, ctx) do
    with nil <- worn(player.guid, ctx),
         spell when spell != nil <- due(player.guid, ctx) do
      wear(player.guid, spell, ctx)
    else
      _ -> :ok
    end
  end

  # The disguise a player's quests call for, or nil.
  defp due(guid, ctx) do
    Enum.find_value(@quests, fn {quest, next} ->
      cond do
        Context.quest_state(ctx, guid, quest) in @under_way ->
          stage(Context.quest_objectives(ctx, guid, quest))

        Context.quest_state(ctx, guid, next) in @under_way ->
          @final

        true ->
          nil
      end
    end)
  end

  defp worn(guid, ctx), do: Enum.find([@costume | @stages], &Context.has_aura?(ctx, guid, &1))

  defp wear(guid, spell, ctx) do
    if worn(guid, ctx) in [spell | if(spell == @final, do: [@costume], else: [])] do
      :ok
    else
      Logger.info(
        "[Disguise] #{guid} wears stage #{Enum.find_index(@stages, &(&1 == spell))} (#{spell})"
      )

      take_off(guid, spell, ctx) ++ [{:apply_aura, guid, spell}]
    end
  end

  defp take_off(guid, but, ctx) do
    for spell <- [@costume | @stages],
        spell != but,
        Context.has_aura?(ctx, guid, spell),
        do: {:remove_aura, guid, spell}
  end
end

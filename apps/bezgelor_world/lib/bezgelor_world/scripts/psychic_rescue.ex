defmodule BezgelorWorld.Scripts.PsychicRescue do
  @moduledoc """
  "Psychic Rescue in Progress" (Quest2 9063 Dominion, 9122 Exile; GitHub #4073): what a captive in the Mind of the Globellum
  says when Focused Totality of Willpower (Spell4 56427, 60935) frees it.

  The rest is the spell's own. It takes up to five of the player's own side in the strip before them
  (`BezgelorWorld.Spell.AoeTargets`), counts them, takes the bondage off them (`BezgelorProtocol.StandingSpells`) and has them
  leave after 10 s; the client plays the glow, the burst and the stars. The other side's captives are the kill step's.

  In a recording of the Exiles' quest (https://www.youtube.com/watch?v=QpPGjBrFrPQ&t=517) eight of nine thank the player,
  1.7 s after they are hit, in the chat and in a bubble. The ninth, with which the step is done, says nothing: the
  Globellum speaks then. docs/design/designed-values.md, "Psychic Rescue in Progress (9063, 9122)".

  The captives themselves (`Captive`) take no part in a fight.
  """
  use BezgelorWorld.Script, spell: [56_427, 60_935]

  alias BezgelorWorld.Script.Context

  @thanks_ms 1_700
  # Spell4Effects 136431 and 147913 (DespawnUnit): a freed captive is there this long.
  @leaves_ms 10_000

  # The quest and the index of its step, by the ability.
  @steps %{56_427 => {9063, 2}, 60_935 => {9122, 2}}
  @count 9

  @granok [510_187, 510_191, 510_192, 510_194, 510_236, 510_244]
  @aurin [510_229, 510_233, 510_234, 510_269, 510_270, 510_271, 510_273, 510_278]
  @mordesh [510_202, 510_203, 510_204, 510_205, 510_282, 510_283, 510_291, 510_301, 510_306]
  @mechari [510_189, 510_190, 510_193, 510_195, 510_201]
  @chua [510_211, 510_212, 510_213, 510_214, 510_215, 510_238, 510_240, 510_241, 510_242]
  @draken [510_254, 510_256, 510_257, 510_258, 510_259, 510_260]

  # LocalizedText ids by the captive's Creature2. The recording has five of them, from an Aurin (510233, 510270), a Granok
  # (510192) and Mordesh (510202, 510203); 510306 came from one not seen well. No table says whose the others are: by their wording, a guess.
  @thanks %{
    52_900 => @granok,
    52_901 => @granok,
    52_902 => @aurin,
    52_903 => @aurin,
    52_904 => @mordesh,
    52_905 => @mordesh,
    52_906 => @mechari,
    52_907 => @mechari,
    52_908 => @chua,
    52_909 => @chua,
    52_910 => @draken,
    52_911 => @draken
  }

  @doc "What each captive may say when it is freed: `%{creature_id => [LocalizedText id]}`."
  @spec thanks() :: %{pos_integer() => [pos_integer()]}
  def thanks, do: @thanks

  # (state: the captives being freed, and until when)
  @impl true
  def on_load(_ctx), do: {[], %{}}

  @impl true
  def on_cast(player, spell4_id, hit, ctx) do
    now = Context.now(ctx)
    freeing = Map.filter(Context.state(ctx), fn {_unit, until} -> until > now end)

    # A selected unit can be in the cast even when no effect reached it.
    # Only removing the captive's standing spell (70359) frees it.
    freed =
      for unit <- hit,
          not is_map_key(freeing, unit),
          %{creature_id: id, alive?: true, thawed?: true} when is_map_key(@thanks, id) <- [
            Context.creature(ctx, unit)
          ],
          do: {unit, id}

    # The one that ends the step is silent.
    speakers = if step_done?(ctx, player, spell4_id), do: Enum.drop(freed, -1), else: freed

    {for(
       {unit, id} <- speakers,
       do: {:timer, {:thanks, unit}, @thanks_ms, Enum.random(@thanks[id])}
     ), Enum.into(freed, freeing, fn {unit, _id} -> {unit, now + @leaves_ms} end)}
  end

  @impl true
  def on_timer({:thanks, unit}, text, ctx) do
    case Context.creature(ctx, unit) do
      %{alive?: true} -> [{:say, unit, {:text_id, text}}]
      _ -> :ok
    end
  end

  defp step_done?(ctx, player, spell4_id) do
    {quest, step} = Map.fetch!(@steps, spell4_id)
    Enum.at(Context.quest_objectives(ctx, player, quest) || [], step, 0) >= @count
  end

  defmodule Captive do
    @moduledoc """
    A captive in the Mind of the Globellum (Creature2 52900 to 52911): it stands where it is, held, and does not fight back
    ("Astral Captive Stunned" is the name of its Creature2ActionSet, 2934). In the recording of the quest the other side's
    fall to the first hit without a blow of their own, and leave no loot.
    """
    use BezgelorWorld.Script, creature: Enum.to_list(52_900..52_911)

    @impl true
    def on_load(_ctx),
      do: [
        {:set_flags, :self,
         %{passive: true, never_fights: true, shared_kill: true, stationary: true, no_loot: true}}
      ]
  end
end

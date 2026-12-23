defmodule BezgelorWorld.Quest.UnservedDailies do
  @moduledoc """
  The rotating daily quests the server cannot see through to the end, so a new one is not handed out
  (`Quest.QuestLog.accept/3` answers `:daily_not_served`).

  A rotating daily is one of a PeriodicQuestGroup that offers fewer quests than it holds; the client draws which
  ones are on offer from the number it was given at login (`Quest.QuestLog.daily_seed/1`,
  `BezgelorCore.PeriodicDraw`). While that number never changed, most of them never came up. Now each of them has its day, and these would sit in the quest
  log without ever moving, or could never be handed in. A quest already in the log is left alone.

  One list, `quest => {reason, objective}`, with the QuestObjective that cannot be done:

    * `:uncounted`: nothing counts the step. Its client row names no unit, group or place (an ActivateEntity with
      `data` 0, or a unit of another instance), so only its text says what it wants: take part in a battleground,
      finish a Prime expedition. 6252's is of type 31, whose meaning is not known. The ten veteran adventures
      (9865-9872, 10011, 10012) are counted by the adventure's end now (`Quest.ContentSteps`), so a holder can finish;
      whether to hand them out again is still open;
    * `:no_units`: the units of the step stand nowhere, most in Arcterra and the Halon Ring;
    * `:no_receiver`: nobody stands to hand it in to, and it has no hand-in by communicator.

  A second, short list (`stories/0`, refused with `:quest_not_served`) has the story quests that follow one that can be
  finished and are a dead end themselves: "Clues in the Ice" (10029, 10421) after Forging Ahead. Its Holo-Scroll
  Terminals (70846) and the last one (73020) stand nowhere. The client gives the places (WorldLocation2 51249 to 51255,
  on the six Pell control panels of the Tower-Engineer's Grotto). The quest after it, "A Scroll Too Far" (10031, 10422),
  needs a disguise, the stolen scroll 72222 and people (72242, 72290) who stand nowhere either. The client rings call
  7632 for 10029 by itself; the server has no message that stops it, so the player who answers is told why.

  `unserved_dailies_test.exs` fails for a quest whose reason no longer holds: take it out of the list then.
  """

  @type reason :: :uncounted | :no_units | :no_receiver

  @quests %{
    # Graylight's Golden Rule
    6252 => {:uncounted, 9543},
    # Dungeon: Prime Sanctuary of the Swordmaiden (Exile)
    9849 => {:uncounted, 18_829},
    # Dungeon: Prime Sanctuary of the Swordmaiden (Dominion)
    9850 => {:uncounted, 18_841},
    # PvP: Battle for Daggerstone Pass (Exile)
    9855 => {:uncounted, 18_852},
    # PvP: Battle for Daggerstone Pass (Dominion)
    9856 => {:uncounted, 18_853},
    # PvP: Battle in the Halls of the Bloodsworn (Exile)
    9857 => {:uncounted, 18_850},
    # PvP: Battle in the Halls of the Bloodsworn (Dominion)
    9858 => {:uncounted, 18_851},
    # PvP: Battle for Walatiki Temple (Exile)
    9859 => {:uncounted, 18_836},
    # PvP: Battle for Walatiki Temple (Dominion)
    9860 => {:uncounted, 18_837},
    # PvP: Warplot Warfare (Exile)
    9861 => {:uncounted, 18_854},
    # PvP: Warplot Warfare (Dominion)
    9862 => {:uncounted, 18_855},
    # Adventure: Veteran War of the Wilds (Exile)
    9865 => {:uncounted, 18_839},
    # Adventure: Veteran War of the Wilds (Dominion)
    9866 => {:uncounted, 18_840},
    # Adventure: Veteran Siege of Tempest Refuge (Exile)
    9867 => {:uncounted, 18_843},
    # Adventure: Veteran Siege of Tempest Refuge (Dominion)
    9868 => {:uncounted, 18_844},
    # Adventure: Veteran Crimelords of Whitevale (Exile)
    9869 => {:uncounted, 18_845},
    # Adventure: Veteran Crimelords of Whitevale (Dominion)
    9870 => {:uncounted, 18_846},
    # Adventure: Veteran The Malgrave Trail (Exile)
    9871 => {:uncounted, 18_847},
    # Adventure: Veteran The Malgrave Trail (Dominion)
    9872 => {:uncounted, 18_848},
    # Expedition: Prime Outpost M-13 (Exile)
    9915 => {:uncounted, 18_932},
    # Expedition: Prime Outpost M-13 (Dominion)
    9916 => {:uncounted, 18_933},
    # Expedition: Prime Rage Logic (Exile)
    9919 => {:uncounted, 18_936},
    # Expedition: Prime Rage Logic (Dominion)
    9920 => {:uncounted, 18_937},
    # Adventure: Veteran Bay of Betrayal (Exile)
    10_011 => {:uncounted, 19_089},
    # Adventure: Veteran Bay of Betrayal (Dominion)
    10_012 => {:uncounted, 19_090},
    # Relocation Tactics
    6259 => {:no_units, 9556},
    # Looking for Companionship
    6276 => {:no_units, 10_148},
    # WANTED: Sporidium [GROUP 5+]
    6409 => {:no_units, 9847},
    # Graylight's Satellite
    6477 => {:no_units, 10_010},
    # Tender Insides
    6488 => {:no_units, 10_044},
    # Halon Ring Round Up
    6515 => {:no_units, 10_107},
    # WANTED: Vlork the Vicious [GROUP 2+]
    6530 => {:no_units, 10_125},
    # A Spirited Eve (Dominion)
    9565 => {:no_units, 18_279},
    # A Spirited Eve (Exile)
    9578 => {:no_units, 18_293},
    # Scare 'Em Silly (Dominion)
    9593 => {:no_units, 18_328},
    # Stellar Splorg Sour (Exile)
    9648 => {:no_units, 18_522},
    # Stellar Splorg Sour (Dominion)
    9649 => {:no_units, 18_523},
    # Cosmotail on the Rocks (Exile)
    9650 => {:no_units, 18_524},
    # Cosmotail on the Rocks (Dominion)
    9651 => {:no_units, 18_525},
    # Cosmoling Chaser (Exile)
    9652 => {:no_units, 18_526},
    # Cosmoling Chaser (Dominion)
    9653 => {:no_units, 18_527},
    # Fueling Graylight's Defenses
    9656 => {:no_units, 18_531},
    # Idols of Gold and Illicit Fortune
    9657 => {:no_units, 18_535},
    # Kick 'em While They're Down
    9658 => {:no_units, 18_536},
    # WANTED: Cerebral [GROUP 5+]
    9659 => {:no_units, 18_537},
    # Shiny Fever
    9664 => {:no_units, 18_538},
    # Slimy Insides
    9677 => {:no_units, 18_542},
    # Stringy Insides
    9678 => {:no_units, 18_543},
    # Jiggly Insides
    9679 => {:no_units, 18_544},
    # Stolen Shinies
    9680 => {:no_units, 18_545},
    # Bloodrock's Betrayal
    9681 => {:no_units, 18_547},
    # Halon Hustle: Dead Drops
    9682 => {:no_units, 18_561},
    # [DAILY] Big Wings, Big Feet (Exile)
    10_046 => {:no_units, 19_145},
    # [DAILY] Big Wings, Big Feet (Dominion)
    10_047 => {:no_units, 19_146},
    # [DAILY] Shudder-Step Giants (Exile)
    10_048 => {:no_units, 19_147},
    # [DAILY] Shudder-Step Giants (Dominion)
    10_049 => {:no_units, 19_148},
    # [DAILY] Frozen Bones (Exile)
    10_050 => {:no_units, 19_149},
    # [DAILY] Frozen Bones (Dominion)
    10_051 => {:no_units, 19_150},
    # [DAILY] Savory Shore (Exile)
    10_052 => {:no_units, 19_151},
    # [DAILY] Savory Shore (Dominion)
    10_053 => {:no_units, 19_152},
    # [DAILY] Dead Snow (Exile)
    10_055 => {:no_units, 19_155},
    # [DAILY] Dead Snow (Dominion)
    10_056 => {:no_units, 19_157},
    # [DAILY] If It's Not One Threat, It's Another [GROUP 2+] (Exile)
    10_057 => {:no_units, 19_159},
    # [DAILY] If It's Not One Threat, It's Another [GROUP 2+] (Dominion)
    10_058 => {:no_units, 19_160},
    # [DAILY] Soulfrost Reaper (Exile)
    10_063 => {:no_units, 19_165},
    # [DAILY] Soulfrost Reaper (Dominion)
    10_064 => {:no_units, 19_166},
    # [DAILY] The Pillar of Kel Havik (Exile)
    10_079 => {:no_units, 19_179},
    # [DAILY] The Pillar of Kel Havik (Dominion)
    10_080 => {:no_units, 19_180},
    # [DAILY] Pride of the North (Exile)
    10_092 => {:no_units, 19_301},
    # [DAILY] Pride of the North (Dominion)
    10_093 => {:no_units, 19_302},
    # [DAILY] What a Frosty Web We Weave (Exile)
    10_452 => {:no_units, 21_141},
    # [DAILY] What a Frosty Web We Weave (Dominion)
    10_453 => {:no_units, 21_142},
    # [DAILY] Apparition Apprehension (Dominion)
    10_454 => {:no_units, 21_143},
    # [DAILY] Apparition Apprehension (Exile)
    10_456 => {:no_units, 21_146},
    # Dungeon: Prime Coldblood Citadel (Exile)
    10_602 => {:no_units, 21_487},
    # Dungeon: Prime Coldblood Citadel (Dominion)
    10_603 => {:no_units, 21_488},
    # Halon Hustle: Accelerite Rush
    6247 => {:no_receiver, nil},
    # Out of Orbit
    6505 => {:no_receiver, nil},
    # Bonfire Night (Dominion)
    9589 => {:no_receiver, nil},
    # Shady Characters (Dominion)
    9591 => {:no_receiver, nil},
    # The Angel's Pilgrimage (Dominion)
    9689 => {:no_receiver, nil}
  }

  @stories %{
    # Clues in the Ice (Exile)
    10_029 => {:no_units, 19_123},
    # Clues in the Ice (Dominion)
    10_421 => {:no_units, 21_102},
    # A Scroll Too Far (Exile)
    10_031 => {:no_units, 19_126},
    # A Scroll Too Far (Dominion)
    10_422 => {:no_units, 21_105}
  }

  @doc "Whether `quest_id` is a rotating daily that cannot be finished here."
  @spec unserved?(non_neg_integer()) :: boolean()
  def unserved?(quest_id), do: is_map_key(@quests, quest_id)

  @doc "The list: the reason and the objective that cannot be done (nil: the hand-in), by quest."
  @spec all() :: %{non_neg_integer() => {reason(), non_neg_integer() | nil}}
  def all, do: @quests

  @doc "Whether `quest_id` is a story quest that cannot be finished here (`stories/0`)."
  @spec unserved_story?(non_neg_integer()) :: boolean()
  def unserved_story?(quest_id), do: is_map_key(@stories, quest_id)

  @doc "The story quests that are not handed out, as `all/0`."
  @spec stories() :: %{non_neg_integer() => {reason(), non_neg_integer() | nil}}
  def stories, do: @stories
end

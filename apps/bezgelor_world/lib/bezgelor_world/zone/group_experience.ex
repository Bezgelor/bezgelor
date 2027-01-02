defmodule BezgelorWorld.Zone.GroupExperience do
  @moduledoc """
  When a kill gives a group member no experience (docs/design/designed-values.md, Groups; our own rule, no retail
  source): somebody of their group took part in the fight at a level `gap/0` or more above theirs.

  Taking part is hitting the creature, healing or shielding somebody it fights, or having its attention. Standing by is
  not, nor is a buff without a heal or a shield. The other member counts at the level they fight at
  (`BezgelorWorld.LevelScaling.level/1`): a mentor at the level they mentor at, a player whom the run scales down at the
  run's. The member who would get the experience is taken at their own level, by which the experience is worked out too.

  A part in the fight counts until the creature is dead or its fight is reset, also when that member has walked away or
  has died since, as long as they are in the zone.

  Only the experience of the kill is held back, with the OmniBits and the guild influence that come with it: loot,
  quests, renown and what an event pays are as before. The player is told so in the chat (`message/0`), once for each
  group and zone. Runs in the zone process and reads ETS only.
  """

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorWorld.Group.Manager
  alias BezgelorWorld.LevelScaling
  alias BezgelorWorld.Zone.CreatureCombat

  @gap 10

  @doc "From how many levels above a member another's part in the fight holds their experience back."
  @spec gap() :: pos_integer()
  def gap, do: @gap

  @doc "The chat line for a player whose kills give no experience."
  @spec message() :: String.t()
  def message,
    do:
      "Your kills give no experience while a group member who fights along is #{@gap} or more levels above you. " <>
        "Quest credit and loot are unchanged."

  @doc """
  Does the kill of creature `dead` (its guid) give player `guid` no experience? `fought` are the killer and those who had
  the creature's attention or hit it. `state` is the zone as it stood before the kill gave anybody anything.
  """
  @spec withheld?(map(), non_neg_integer(), [non_neg_integer()], non_neg_integer()) :: boolean()
  def withheld?(state, guid, fought, dead) do
    with %{^guid => %{character: %{id: character_id}}} when is_integer(character_id) <-
           state.player_info,
         %{^guid => %Entity{level: level}} <- state.entities do
      creature = state.zone_creatures.creatures[dead]

      character_id
      |> Manager.members()
      |> Enum.map(&EntityId.player/1)
      |> Enum.any?(fn other ->
        info = state.player_info[other]

        other != guid and info != nil and LevelScaling.level(info) - (level || 1) >= @gap and
          (other in fought or CreatureCombat.took_part?(creature, other))
      end)
    else
      _ -> false
    end
  end
end

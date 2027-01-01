defmodule BezgelorWorld.Progress.ReputationOverrides do
  @moduledoc """
  Standings a kill gives the player with a faction the reputation window does not track (Faction2
  flag bit 0), so ServerReputationUpdate cannot carry them: the client is told by
  ServerReputationOverrideAdd instead (`BezgelorProtocol.Packets.World.ServerReputationOverrideAdd`),
  which it consults ahead of its reputation list.

  Coldburrow Cavern (Northern Wilds): killing the Coldburrow Xenobreeder (Creature2 36884) makes the
  other Coldburrow Skeech (Faction2 463, hostile to the Exiles' 165 by its relationship rows) neutral,
  yellow, to the player for good, and to every member of their group the kill credits (a community tester,
  2026-12-11, from retail: "gelb werden für immer", "für gruppe"). The client tables hold no trace of
  it. Designed: the amount 0.0 (Neutral, the middle of the ladder), kept as the character's
  reputation with 463 (`character_reputations`), so it lasts; the zone sends the override at every
  entry (`packets/2`), and the Skeech no longer start a fight with that player
  (`Zone.CreatureCombat.aggro_target/3`, `peaceful?/2`); the player can still attack them, as a
  yellow unit can be attacked (docs/design/designed-values.md, "The Coldburrow Skeech after the
  Xenobreeder").

  A standing a quest gives keeps units from starting a fight the same way (`peaceful?/2`), but needs no override:
  the Torine of Wilderrun (Faction2 1240) after "The Deathbringer's Sword" (6424, `Quest.Info.unlisted_reputations/1`).
  The client tracks 1240, so ServerReputationUpdate and the list of ServerPlayerCreate carry it.
  """

  alias BezgelorProtocol.Packets.World.{ServerReputationOverrideAdd, ServerStoryPanelCustomShow}
  alias BezgelorWorld.Faction

  # creature id => [{faction, amount}] its death sets for each credited player
  @kills %{
    36_884 => [{463, 0.0}]
  }

  # faction => the story panel the player sees when the standing is given (StoryPanel 1566: text
  # 116109 "The Skeech in the area appear to recognize your superiority and are cautiously avoiding
  # you!", window type 1, 8000 ms, style 0; seen on a retail screenshot of the Xenobreeder's death)
  @panels %{
    463 => %ServerStoryPanelCustomShow{text_id: 116_109, panel_type: 1, duration_ms: 8_000, style: 0}
  }

  @doc "The story panel shown when a standing with `faction` is given (nil for none)."
  @spec panel(non_neg_integer()) :: struct() | nil
  def panel(faction), do: Map.get(@panels, faction)

  @factions @kills |> Map.values() |> List.flatten() |> Enum.map(&elem(&1, 0)) |> Enum.uniq()

  # The factions a quest's hand-in makes neutral (`Quest.Info.unlisted_reputations/1`).
  @quest_factions [1240]
  @standings @factions ++ @quest_factions

  @doc "The `{faction, amount}` standings creature `creature_id` dying gives the credited players."
  @spec for_kill(non_neg_integer()) :: [{non_neg_integer(), float()}]
  def for_kill(creature_id), do: Map.get(@kills, creature_id, [])

  @doc "The factions a standing here is about."
  @spec factions() :: [non_neg_integer()]
  def factions, do: @factions

  @doc "Is `faction` one of them?"
  @spec override?(non_neg_integer()) :: boolean()
  def override?(faction), do: faction in @factions

  @doc "The overrides to send player unit `guid` whose reputation amounts are `reputation`."
  @spec packets(non_neg_integer(), map()) :: [struct()]
  def packets(guid, reputation) do
    for faction <- @factions,
        {:ok, amount} <- [Map.fetch(reputation || %{}, faction)],
        do: %ServerReputationOverrideAdd{unit_id: guid, faction_id: faction, value: amount}
  end

  @doc """
  Does a standing here keep a unit of `unit_faction` from starting a fight with a player whose
  reputation amounts are `reputation`? Yes when the player holds one with that faction or an
  ancestor at Neutral or better (`Faction.client_disposition/3`).
  """
  @spec peaceful?(map() | nil, non_neg_integer() | nil) :: boolean()
  def peaceful?(reputation, unit_faction) when is_map(reputation) and is_integer(unit_faction) do
    Enum.any?(@standings, &Map.has_key?(reputation, &1)) and
      Faction.reputation_disposition(unit_faction, Map.take(reputation, @standings)) in [:neutral, :friendly]
  end

  def peaceful?(_reputation, _unit_faction), do: false
end

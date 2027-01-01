defmodule BezgelorWorld.Zone.Distraction do
  @moduledoc """
  The holograms of Holographic Distraction at work (`BezgelorWorld.Spell.Distraction` has the evidence): once a
  second, each one's debuff goes on the foes in its reach that are not under it yet.

  Only the creatures filed near a hologram are looked at (`Creatures.in_range/5`), and nothing at all in a zone
  without one.
  """

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Faction
  alias BezgelorWorld.Spell.Distraction
  alias BezgelorWorld.Zone.{Creatures, Summons}

  # (prerequisite 30697: alive and not in a fight)
  @busy [:combat, :evade, :dead]

  @doc "The casts due now: `{hologram guid, cast request}` for each foe that comes under one."
  @spec casts(map(), integer()) :: [{non_neg_integer(), map()}]
  def casts(state, now) do
    for {guid, %{distracts: radius, owner: owner}} <- Summons.summons(state),
        faction = owner_faction(state, owner),
        hologram = Creatures.get(state.zone_creatures, guid, now),
        foe <- Creatures.in_range(state.zone_creatures, hologram.entity.position, radius, false, now),
        foe.entity.guid != guid,
        foe.ai.state not in @busy,
        not distracted?(foe),
        foe |> ServerEntityCreate.creature_factions() |> elem(0) |> Faction.disposition(faction) == :hostile,
        uniq: true,
        do: {guid, %{spell4_id: Distraction.debuff(), target_id: foe.entity.guid, user_initiated: false}}
  end

  defp distracted?(creature) do
    Enum.any?(Map.get(creature, :auras) || %{}, fn {_id, aura} -> Map.get(aura, :spell4_id) == Distraction.debuff() end)
  end

  defp owner_faction(state, owner) do
    case Map.get(state.player_info, owner) do
      %{character: %{faction_id: faction}} -> faction
      _ -> nil
    end
  end
end

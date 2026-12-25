defmodule BezgelorWorld.Spell.StandingStill do
  @moduledoc """
  "While standing still for the full cast": the tier 4 bonus of the Esper's Telekinetic Strike and
  Mind Over Body (tooltip texts 507892 and 507793).

  From Spell4 rank 5 (tier 4) on, each ability has two damage or heal rows: one whose caster must be
  under a marker spell (77165 for Telekinetic Strike, prerequisite 35955; 77237 for Mind Over Body,
  36007) and one whose caster must not be (35956, 36008). The client's data removes the markers on
  movement (77174, 77238, "Remove Tier 4 Buff", cast by the Esper's On Start 75261) but no row puts
  them on, and their own rows have no duration.

  Designed: the marker belongs to the cast, not to the player's auras. A cast starts with it, loses it
  at the first step its caster takes, and its own effect rows read it when it executes. So it can't
  outlast the cast, however that ends (executed, cancelled, interrupted), nor help another one.
  """

  alias BezgelorWorld.Spell.EsperProcs

  @telekinetic_strike 77_165
  @mind_over_body 77_237

  @markers Map.merge(
             Map.new(52_354..52_358, &{&1, @telekinetic_strike}),
             Map.new(54_900..54_904, &{&1, @mind_over_body})
           )

  @typedoc "A cast's marker spell and where its caster stood when it began; nil: none, or lost."
  @type t :: %{marker: pos_integer(), from: tuple()} | nil

  @doc "What a cast of `spell4` by `unit` starts with."
  @spec start(map(), map()) :: t()
  def start(%{id: id}, %{type: :player, position: from}) do
    case @markers do
      %{^id => marker} -> %{marker: marker, from: from}
      _ -> nil
    end
  end

  def start(_spell4, _unit), do: nil

  @doc """
  The caster is at `position` now (nil: it moved, where to is not known). Measured from where the
  cast began, by the step that also counts for Tactician (`EsperProcs.stepped?/2`): a client at rest
  reports positions that differ a little.
  """
  @spec moved(t(), tuple() | nil) :: t()
  def moved(nil, _position), do: nil

  def moved(%{from: from} = still, position),
    do: if(EsperProcs.stepped?(from, position), do: nil, else: still)

  @doc """
  The caster as the cast's effect rows see it: under the marker when it stood still up to now. (Its
  position is looked at again, for a caster the server moved.)
  """
  @spec caster(map(), t()) :: map()
  def caster(unit, still) do
    case moved(still, Map.get(unit, :position)) do
      nil -> unit
      %{marker: marker} -> Map.update(unit, :auras, [marker], &[marker | &1])
    end
  end
end

defmodule BezgelorWorld.Scripts.ExplorersUnionMuseum do
  @moduledoc """
  The seven artifacts in the Explorers Union Headquarters of Sylvan Glade, Celestion (#1443).

  Their use is the generic activation (Spell4 1817, "Reading Artifact Information", 2 s) and their
  Creature2 rows name no text. The client has the seven cards as StoryPanel rows 2164 to 2170, in the
  order of the creatures: each body opens with the name of its artifact and its date. No row names the
  other, so the pairing is by name (derived). A reader gets the card with the row's own window, duration
  and style; the client lets only Exiles read (`prerequisiteIdAnimState` 19).
  """
  use BezgelorWorld.Script,
    creature: [47_944, 47_951, 47_952, 47_953, 47_954, 47_955, 47_956]

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow

  # Creature2 => the LocalizedText of its StoryPanel row's body.
  @cards %{
    # Eldan Tech Fragments (StoryPanel 2164)
    47_944 => 438_324,
    # The Arm of the Blademother (2165)
    47_951 => 438_327,
    # Eldan Lockbox (2166)
    47_952 => 438_338,
    # Pre-Ascension Eldan Sword (2167)
    47_953 => 438_343,
    # The Scroll of the Masters (2168)
    47_954 => 438_344,
    # Eldan Datachron (2169)
    47_955 => 438_346,
    # Shrine-Maiden Statue (2170)
    47_956 => 438_347
  }
  @duration_ms 15_000

  @doc "The text of each artifact's card, by Creature2 id."
  @spec cards() :: %{non_neg_integer() => non_neg_integer()}
  def cards, do: @cards

  @impl true
  def on_activate(%{guid: player}, %{creature_id: artifact}, :activate, _ctx) do
    panel =
      ServerStoryPanelCustomShow.new(:default, Map.fetch!(@cards, artifact),
        duration_ms: @duration_ms
      )

    [{:packet, player, panel}]
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok
end

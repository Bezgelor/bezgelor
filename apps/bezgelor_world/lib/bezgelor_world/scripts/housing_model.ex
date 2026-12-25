defmodule BezgelorWorld.Scripts.HousingModel do
  @moduledoc """
  The Housing Model hologram (Creature2 26350) at the Housing of the Future exhibits, one in Illium and one in Thayd,
  both captured: using it offers a player the trip to their residence (GitHub #1009, #3317).

  Its activate spell (Spell4 116, "Activating Housing Model") has only an Activate effect, so what the use does was
  the server's. Two recordings of "Housing of the Future" show it (9159 in Illium: FearedAngel, 2016-06-29,
  https://www.youtube.com/watch?v=VZJO0GrTV50&t=836; 9160 in Thayd: Wintherman, 2016-10-18,
  https://www.youtube.com/watch?v=73ba5XMFOCg&t=55): as the cast ends, the hologram says "Protostar technology
  transports you to your house... for money!" (LocalizedText 248878; a bubble, and "[NPC Say] Housing Model" in the
  chat), and a window asks "Teleport to your home in the sky?" (315604), Yes or No. The quest's step (QuestObjective
  18082, in Illium 18081) is done by the use, before the answer. A yes takes the player home, and one who says no stays.

  The window is ClientSideInteraction 469, which Spell4 39110 opens ("Teleport to the Skymap - Yes/No - CSI"); its one
  effect, HousingTeleport, runs on a yes and is Recall - House's own (`Zone.HousingHooks.recall/2`): the residence's
  entrance, from where the exit pad leads back to the hologram, or a chat line for a player without a residence. The
  hologram asks for level 14 (prerequisite 24216), at which a character gets its residence.

  Ours: a player in combat is told so, as at the exit pad (`Zone.HousingExit`), and not asked. The hologram stays in
  view after it did its step (`unit?/1`).
  """
  use BezgelorWorld.Script, creature: [26_350], name: "HousingModel"

  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Zone.HousingExit

  @line 248_878
  @question 39_110

  @doc "Is it the Housing Model? The zone does not hide it as a spent quest unit."
  def unit?(creature_id), do: creature_id == 26_350

  @doc "The question that offers a trip from the exhibit to the player's residence."
  def question?(spell4_id), do: spell4_id == @question

  @impl true
  def on_activate(%{guid: player}, _unit, :activate, ctx) do
    cond do
      Context.in_combat?(ctx, player) ->
        [{:packet, player, ServerChat.system(HousingExit.combat_message())}]

      # Used again with the window still open.
      Context.interaction_open?(ctx, player, @question) ->
        :ok

      true ->
        [{:say, :self, {:text_id, @line}}, {:player_cast, player, @question, player}]
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok
end

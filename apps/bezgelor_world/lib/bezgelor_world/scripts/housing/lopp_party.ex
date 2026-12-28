defmodule BezgelorWorld.Scripts.Housing.LoppParty do
  @moduledoc """
  The guests of the Lopp Party (HousingPlugItem 344, a 1x2 plot plug; GitHub #1020). A finished plug stands them
  (`BezgelorWorld.Housing.Plugs.prop_units/2`); its challenge is `BezgelorWorld.Scripts.Housing.ShinyVindChase`.
  Research: `docs/research/2026-12-25-housing-party-plugs.md`.

  The client says the lines of the Glitterseek Partygoers and of Pasang itself (their GossipSets), shows Hariti's hearts
  and has Pasang kneel. Chief Sengemi has no GossipSet, and the client's texts have a host's speech for a festival of
  the Glitterseek (389602, 389603 and 389611), so this script says it.

  **Designed** (docs/design/designed-values.md, "Lopp Party guests"): that the speech is the chief's, that it is said one
  line at a time and begins again after a pause, for players near the chief. Logs `[Script] LoppParty`.
  """
  use BezgelorWorld.Script, map: 1229

  alias BezgelorWorld.Script.Context

  @chief 42_373
  # Text ids: he greets Lopps and big friends, says what is celebrated, and bids them eat, dance and chase the vinds.
  @speech [389_602, 389_603, 389_611]
  @line_ms 8_000
  @pause_ms 60_000
  # A player this near hears it (m).
  @earshot 20.0

  @doc "The text ids of Chief Sengemi's speech, in order."
  def speech, do: @speech

  @impl true
  def on_load(_ctx), do: [{:timer, :speech, @line_ms, 0}]

  # Line `n` of the speech, by each chief with a player in earshot. With nobody there it begins again.
  @impl true
  def on_timer(:speech, n, ctx) do
    speakers =
      for %{guid: guid, position: at} <- Context.creatures(ctx, @chief),
          Context.players_in_range(ctx, at, @earshot) != [],
          do: guid

    says = for guid <- speakers, do: {:say, guid, {:text_id, Enum.at(@speech, n)}}
    says ++ [next(speakers, n + 1)]
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp next([], _n), do: {:timer, :speech, @line_ms, 0}
  defp next(_speakers, n) when n < length(@speech), do: {:timer, :speech, @line_ms, n}
  defp next(_speakers, _n), do: {:timer, :speech, @pause_ms, 0}
end

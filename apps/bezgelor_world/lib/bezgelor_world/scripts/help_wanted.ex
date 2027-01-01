defmodule BezgelorWorld.Scripts.HelpWanted do
  @moduledoc """
  Help Wanted (challenge 708, "Clear Used Wine Glasses and Bottles"), the bar of Legion's Way in Illium.
  GitHub #3207: handing a glass to the bartender did nothing. A glass counted as it was picked up, once per
  glass, and each was gone for its own respawn time.

  What retail did (the recording https://www.youtube.com/watch?v=QXt_ymQ6bls&t=28, 2015, and the client's
  tables):

    * a glass or the bottle (Creature2 41039, 41043, "Collect", 2 s) counts nothing when it is picked up;
    * the player brings it to Sommelier Imbiron (40533, "Assist", 1 s), whom the client offers for use while
      the challenge runs (prerequisite 30140), and that counts one of the 9, 12 and 18;
    * one glass goes with each trip: 18 trips in the recorded run, none with two;
    * there are five of them on the tables and the run took eighteen, so a glass is soon back.

  Designed (docs/design/designed-values.md, "The bar of Legion's Way"): the glass picked up is out of that
  player's view alone, and is back after `back_ms/0`; a second one picked up on the same trip stays where it is.

  Logs `[HelpWanted]`.
  """
  use BezgelorWorld.Script, map: 22, name: "HelpWanted"

  require Logger

  alias BezgelorWorld.Script.Context

  @challenge 708
  @sommelier 40_533
  @glasses [41_039, 41_043]
  @back_ms 20_000

  @doc "Challenge 708."
  def challenge, do: @challenge

  @doc "Creature2 40533, Sommelier Imbiron."
  def sommelier, do: @sommelier

  @doc "The wine glass and the wine bottle (Creature2 41039, 41043)."
  def glasses, do: @glasses

  @doc "How long a glass a player picked up is out of their view (ms)."
  def back_ms, do: @back_ms

  # `carried`: player => when the run ends in which they picked up the glass they carry (the glass of an
  # abandoned run is not handed in in the next).
  @impl true
  def on_load(_ctx), do: {[], %{carried: %{}}}

  @impl true
  def on_activate(%{guid: player}, %{creature_id: cid, guid: glass}, _kind, ctx)
      when cid in @glasses do
    s = Context.state(ctx)

    case Context.challenge(ctx, player, @challenge) do
      %{ends_at: ends_at} ->
        if s.carried[player] == ends_at do
          :ok
        else
          Logger.debug("[HelpWanted] #{player} picked up a glass")

          {[{:hide_from, player, glass}, {:timer, {:back, player, glass}, @back_ms}],
           %{s | carried: Map.put(s.carried, player, ends_at)}}
        end

      nil ->
        :ok
    end
  end

  def on_activate(%{guid: player}, %{creature_id: @sommelier}, _kind, ctx) do
    s = Context.state(ctx)

    case {Context.challenge(ctx, player, @challenge), s.carried[player]} do
      {%{ends_at: ends_at, count: count}, ends_at} ->
        Logger.debug("[HelpWanted] #{player} handed in glass #{count + 1}")

        {[{:challenge, player, {:advance, 1}, @challenge}],
         %{s | carried: Map.delete(s.carried, player)}}

      _ ->
        :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer({:back, player, glass}, _data, _ctx), do: [{:show_to, player, glass}]
  def on_timer(_name, _data, _ctx), do: :ok
end

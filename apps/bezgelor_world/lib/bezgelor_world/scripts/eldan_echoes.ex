defmodule BezgelorWorld.Scripts.EldanEchoes do
  @moduledoc """
  Eldan Echoes (challenge 1091, "Locate the four recordings contained in the Eldan antennas located around
  Star-Comm Basin"). The four antennas (Creature2 59687) could be tuned and nobody spoke, and the challenge started
  from the log only.

  The client offers an antenna only while the challenge is locked or runs (Prerequisite 29428), so 1091 stays locked
  until the first tuning (`Challenge.unlocked_by_starter?/1`). Later runs start from the log.

  What the client and a recording (https://www.youtube.com/watch?v=wtyHikQiJ0c&t=1465, 2015) show:

    * tuning an antenna (Spell4 70013, a button held for 2 s) starts the challenge at 0 of 2, and the hologram of
      Artemis Zin (59707) appears beside it for about ten seconds and says text 569500;
    * the antenna can be tuned again after that. The goals are 2, 3 and 4 of four recordings, so each antenna counts once, and
      the one that started it counts when it is tuned again;
    * the client has four antennas and four holograms in one order (59687 and 59698 to 59700, 59706 to 59709), and four texts in the
      same order (569499 to 569502), each clearly the words of its hologram.

  Sightings put Artemis Zin and Lieutenant Marcellus beside two of the antennas. Which of the other two has the
  Caretaker and which Kevo is our choice (docs/design/designed-values.md, "Eldan Echoes").
  """
  use BezgelorWorld.Script, creature: [59_687], name: "EldanEchoes"

  alias BezgelorWorld.Script.Context

  @challenge 1091

  # The antenna, its hologram, where that one stands, and what it says.
  @recordings [
    %{
      antenna: {-418.0, -1050.5, 47.0},
      hologram: 59_706,
      at: {-415.0, -1050.5, 46.5},
      text: 569_499
    },
    %{
      antenna: {216.0, -972.5, 215.0},
      hologram: 59_707,
      at: {218.0, -971.71, 217.0},
      text: 569_500
    },
    %{
      antenna: {171.0, -1051.5, -346.0},
      hologram: 59_708,
      at: {169.3, -1051.5, -343.5},
      text: 569_501
    },
    %{
      antenna: {-239.0, -1080.5, -290.0},
      hologram: 59_709,
      at: {-242.0, -1080.88, -290.0},
      text: 569_502
    }
  ]

  @doc "Challenge 1091."
  def challenge, do: @challenge

  @doc "The four antennas with their holograms."
  def recordings, do: @recordings

  @doc "How long a hologram stays (ms)."
  def stay_ms, do: 10_000

  # `heard`: player => the end of the run in which this antenna counted (another run ends at another time).
  @impl true
  def on_load(_ctx), do: {[], %{heard: %{}}}

  @impl true
  def on_activate(%{guid: player}, _unit, :activate, ctx) do
    s = Context.state(ctx)
    heard = Map.filter(s.heard, fn {p, ends_at} -> ends_at(ctx, p) == ends_at end)

    case ends_at(ctx, player) do
      nil ->
        {[{:challenge, player, :start, @challenge} | play(ctx, player)], %{s | heard: heard}}

      _ when is_map_key(heard, player) ->
        {play(ctx, player), %{s | heard: heard}}

      ends_at ->
        {[{:challenge, player, {:advance, 1}, @challenge} | play(ctx, player)],
         %{s | heard: Map.put(heard, player, ends_at)}}
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer({:gone, player}, _data, _ctx), do: [gone(player)]
  def on_timer(_name, _data, _ctx), do: :ok

  # The hologram is the player's own, so two who tune one antenna hear it once each.
  defp play(ctx, player) do
    with %{position: position} <- Context.owner(ctx),
         %{} = recording <- Enum.find(@recordings, &(apart(&1.antenna, position) < 5.0)) do
      [
        gone(player),
        {:spawn, recording.hologram, recording.at,
         keep_height: true, only_for: player, tag: {:recording, player}},
        {:say, {:spawned, {:recording, player}}, {:line, recording.text}},
        {:timer, {:gone, player}, stay_ms()}
      ]
    else
      _ -> []
    end
  end

  defp gone(player), do: {:despawn, {:spawned, {:recording, player}}}

  defp ends_at(ctx, player) do
    case Context.challenge(ctx, player, @challenge) do
      %{ends_at: ends_at} -> ends_at
      _ -> nil
    end
  end

  defp apart({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)
end

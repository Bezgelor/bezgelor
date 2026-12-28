defmodule BezgelorWorld.Scripts.OpeningDoors.Epilogue do
  @moduledoc """
  Drusera and the Prime Security Avatar from the reveal in the Genesis Chamber to the burning lab: who stands
  where, and what they say. Read from two recordings of the live game (Dominion, both to the hand-in): E7QR8vuJqHA
  (2014, 17:14 to 19:20), and LovOx8tUx18 (2016, 12:52 to 13:57), whose chat shows one of the five lines in the lab.

    * after the talk her three lines, 6 s apart, the last with the datacube it offers;
    * 3 s after the datacube "Let's return to Exo-Lab Prime"; 1.5 s later she dissolves, and waits on the pod of
      the way back (not there yet 17 s after the line in the one recording, there 68 s after it in the other);
    * back in the lab the Avatar is there, she comes 6.5 s later, and they have five lines in 15 s. The lines a reload
      cuts off stay unsaid.

  Their places in the lab are the client's markers 39041 and 39042, on either side of the pad's foot. Each player
  has their own two.
  """

  alias BezgelorCore.Telegraph
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.OpeningDoors.Lines

  @drusera 48_318
  @avatar 48_320

  @reveal [{0, 442_871}, {6_000, 442_872}, {12_200, 442_873}]
  @farewell_ms 3_000
  @farewell 442_874
  @dissolve_ms 1_500
  # Designed: between the two recordings.
  @waits_ms 20_000
  # On the rim of the pod's inner ring, left of a player who comes from the bridge (measured on the frames).
  @waiting {-3.3, -749.6, -5.5}

  @avatar_marker 39_041
  @drusera_marker 39_042
  # {ms after the arrival, who, LocalizedText}
  @lab [
    {0, :avatar, 443_047},
    {5_000, :avatar, 443_049},
    {8_000, :drusera, 443_055},
    {13_000, :drusera, 443_056},
    {15_000, :avatar, 443_057}
  ]
  @drusera_comes_ms 6_500

  @still %{passive: true, invulnerable: true, stationary: true}

  @doc "Her words after the talk; `unit` is the Drusera of the platform."
  def reveal(guid, unit) do
    for {ms, text} <- @reveal, action <- at(guid, {:reveal, text}, ms, {unit, text}), do: action
  end

  @doc "The chamber's datacube has been read."
  def farewell(guid, unit), do: at(guid, :farewell, @farewell_ms, unit)

  @doc "She waits by the way back (at once, for a player who comes back to that step)."
  def wait(guid), do: appear({:waiting, guid}, guid, @drusera, @waiting, {-0.3, -749.6, 12.0})

  @doc "The player is back in the lab: `marker` answers a WorldLocation2's position, `pad` is where they stand."
  def lab(guid, marker, pad) do
    case {marker.(@avatar_marker), marker.(@drusera_marker)} do
      {avatar, drusera} when avatar != nil and drusera != nil ->
        [{:despawn, {:spawned, {:waiting, guid}}}] ++
          appear({:lab_avatar, guid}, guid, @avatar, avatar, pad) ++
          at(guid, :drusera, @drusera_comes_ms, {drusera, pad}) ++
          for(
            {ms, who, text} <- @lab,
            action <- at(guid, {:lab, text}, ms, {who, text}),
            do: action
          )

      _ ->
        []
    end
  end

  @doc "A timer of the scene, during the step it belongs to (`:cube`, `:return`, `:escape` or another)."
  def on_timer(ctx, guid, {:reveal, _}, {unit, text}, :cube), do: Lines.say(ctx, guid, unit, text)

  def on_timer(ctx, guid, :farewell, unit, :return),
    do: Lines.say(ctx, guid, unit, @farewell) ++ at(guid, :dissolve, @dissolve_ms, unit)

  def on_timer(_ctx, guid, :dissolve, unit, :return),
    do: [{:hide_from, guid, unit} | at(guid, :waits, @waits_ms, nil)]

  def on_timer(_ctx, guid, :waits, _data, :return), do: wait(guid)

  def on_timer(_ctx, guid, :drusera, {place, pad}, :escape),
    do: appear({:lab_drusera, guid}, guid, @drusera, place, pad)

  def on_timer(ctx, guid, {:lab, _}, {who, text}, :escape),
    do: Lines.say(ctx, guid, {:spawned, {lab_tag(who), guid}}, text)

  def on_timer(_ctx, _guid, _key, _data, _step), do: []

  @doc "Both of them in the lab without their lines, for a player who comes back to the escape (a wake, a relog)."
  def stand(ctx, guid, marker, pad) do
    for {tag, creature, id} <- [
          {:lab_avatar, @avatar, @avatar_marker},
          {:lab_drusera, @drusera, @drusera_marker}
        ],
        Context.spawned(ctx, {tag, guid}) == [],
        place = marker.(id),
        action <- appear({tag, guid}, guid, creature, place, pad),
        do: action
  end

  @doc "Is this the timer of the words that offer the chamber's datacube?"
  def offers_cube?(key), do: key == {:reveal, elem(List.last(@reveal), 1)}

  @doc "What is still to come is off (a reload, a logout, the rescue)."
  def stop(guid) do
    keys =
      [:farewell, :dissolve, :waits, :drusera] ++
        for({_, text} <- @reveal, do: {:reveal, text}) ++
        for({_, _, text} <- @lab, do: {:lab, text})

    for key <- keys, do: {:cancel_timer, {:epilogue, key, guid}}
  end

  @doc "The player's own two are gone."
  def clear(guid) do
    for tag <- [:waiting, :lab_avatar, :lab_drusera], do: {:despawn, {:spawned, {tag, guid}}}
  end

  defp at(guid, key, ms, data), do: [{:timer, {:epilogue, key, guid}, max(ms, 1), data}]

  defp lab_tag(:avatar), do: :lab_avatar
  defp lab_tag(:drusera), do: :lab_drusera

  defp appear(tag, guid, creature, place, towards) do
    [
      {:despawn, {:spawned, tag}},
      {:spawn, creature, place,
       tag: tag,
       only_for: guid,
       faction: 219,
       birth: true,
       keep_height: true,
       yaw: Telegraph.angle_to(place, towards)},
      {:set_flags, {:spawned, tag}, @still}
    ]
  end
end

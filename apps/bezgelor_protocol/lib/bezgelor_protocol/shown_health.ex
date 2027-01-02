defmodule BezgelorProtocol.ShownHealth do
  @moduledoc """
  A creature's health as its client is told it.

  The client has a unit's health as a whole number (stat 0, a uint32) and its maximum as a float32 (property 7,
  BaseHealth). Above 2^24 a float32 no longer holds every whole number: 51,803,843 arrives as 51,803,844. An unhurt
  creature then counts as hurt for the client's own add-ons, which compare the two (Nameplates.lua `DrawHealth`: a bar
  over whoever is hurt). So an unhurt creature is sent the number its maximum arrives as, and a hurt one stays below
  it. Only what is sent: the creature's health on the server is untouched, and up to 2^24 nothing changes.
  """

  import Bitwise

  @exact 1 <<< 24

  @doc "The health to send for a creature with `health` of `max`."
  @spec of(term(), term()) :: term()
  def of(health, max) when is_integer(health) and is_number(max) and max > @exact do
    <<arrives::float-32>> = <<max / 1::float-32>>
    arrives = trunc(arrives)
    if health >= max, do: arrives, else: min(health, arrives - 1)
  end

  def of(health, _max), do: health
end

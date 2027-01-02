defmodule BezgelorWorld.Scripts.Cannonball do
  @moduledoc """
  The two delivery cannons of Cankertube Swamp in Blighthaven (Creature2 53718, the Dominion's DRED Parcel Delivery
  Chute, and 53719, the Exiles' XAS-press Delivery Cannon) and the challenge "Cannonball" (1032: go through 10, 15 and
  20 Hologram Rings 53722).

  What retail did (a recording of 2018: https://www.youtube.com/watch?v=UGXNF4egJC0, and the client tables):

    * a player gets into the cannon (0:11); that starts the challenge, 3:00 on the clock and 1 already counted;
    * the seat has a bar of two buttons, Cannon Fire (58615) and the way out: ActionBarShortcutSet 491
      (`BezgelorWorld.Zone.VehicleSeats.bar/1`);
    * the shot carries them along the rings in front of the cannon and into the Globellum, whose rings they swim
      through. The rings count by the ordinary way (`BezgelorWorld.Zone.PassThrough`).

  The shot is Spell4 70577 "Challenge Cannon Motion" (800 m along the player's facing, no fall damage for 10 s, twice
  the speed for 4 s), which the player's own client flies. The cannon casts it: Cannon Fire itself holds nothing but a
  signal to the server.

  Designed (docs/design/designed-values.md, "Cannonball"): the one counted for getting in is given only when getting in
  starts the challenge, so that it is had once in a run. Logs `[Cannonball]`.
  """
  use BezgelorWorld.Script, creature: [53_718, 53_719]

  require Logger

  alias BezgelorWorld.Script.Context

  @challenge 1032
  @motion 70_577

  @doc "The challenge's id."
  def challenge, do: @challenge

  @doc "The spell of the shot."
  def motion, do: @motion

  @impl true
  def on_activate(%{guid: player}, _unit, :activate, ctx) do
    # (A challenge that cannot start now, on its cooldown or with another of its type running, does not advance either.)
    if Context.challenge(ctx, player, @challenge) == nil,
      do: [
        {:challenge, player, :offer, @challenge},
        {:challenge, player, {:advance, 1}, @challenge}
      ],
      else: :ok
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_signal(:fire, %{player: player}, ctx) do
    if Context.seated_in(ctx, player) == ctx.owner do
      Logger.debug("[Cannonball] #{ctx.owner} fires #{player}")
      # Out of the seat first, facing as the cannon does: a seated player is not moved.
      [{:leave_vehicle, player}, {:cast, :self, @motion, player}]
    else
      :ok
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Scripts.CannonFire do
  @moduledoc """
  Cannon Fire (Spell4 58615), the button of the seat in a delivery cannon: the cannon the player sits in fires them
  (`BezgelorWorld.Scripts.Cannonball`).
  """
  use BezgelorWorld.Script, spell: [58_615]

  alias BezgelorWorld.Script.Context

  @impl true
  def on_cast(player, _spell4_id, _hit, ctx) do
    case Context.seated_in(ctx, player) do
      nil -> :ok
      cannon -> [{:signal, {:creature, cannon}, :fire, %{player: player}}]
    end
  end
end

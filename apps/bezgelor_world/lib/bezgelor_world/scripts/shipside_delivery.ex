defmodule BezgelorWorld.Scripts.ShipsideDelivery do
  @moduledoc """
  Shipside Delivery (challenge 958, Spaceport Alpha in Illium; GitHub #982): "Find and Deliver Goods in
  Spaceport Alpha", 3, 5 or 6 deliveries in 3:00. This module is the Delivery Plans' (Creature2 45557),
  the one below the goods'.

  Using the plans starts the challenge (retail recordings). What a delivery was no recording found shows,
  and the client's rows say only this much: three goods, offered while the challenge runs (prerequisite
  18283), and for each a carrying aura that makes its bearer faster and ends with the challenge.

  Designed (docs/design/designed-values.md, "Shipside Delivery"): a good is brought to the Delivery Plans.
  Coming within `hand_over_range/0` of them with one counts a delivery and takes the good off the player.
  """
  use BezgelorWorld.Script, creature: [45_557], range: 5.0, sweep: true

  alias BezgelorWorld.Script.Context

  @challenge 958

  # Good => the aura of carrying it: Fuel Barrel (44542 "Carrying Fuel"), Cell Generator and Aerial Relay.
  @goods %{45_444 => 44_542, 45_447 => 44_590, 45_450 => 44_591}

  @doc "Challenge 958, Shipside Delivery."
  def challenge, do: @challenge

  @doc "The goods: Creature2 id => the Spell4 a player carrying it is under."
  def goods, do: @goods

  @doc "How close to the Delivery Plans a good is handed over (m)."
  def hand_over_range, do: 5.0

  @doc "The carrying aura a player is under, or nil."
  def carrying(ctx, player),
    do: Enum.find(Map.values(@goods), &Context.has_aura?(ctx, player, &1))

  @impl true
  def on_activate(%{guid: player}, _unit, :activate, _ctx),
    do: [{:challenge, player, :start, @challenge}]

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_enter_range(%{guid: player} = p, ctx) do
    aura = carrying(ctx, player)

    if aura != nil and Map.get(p, :alive?, true) and
         Context.challenge(ctx, player, @challenge) != nil,
       do: [
         {:remove_aura, player, aura},
         {:challenge, player, {:advance, 1}, @challenge}
       ],
       else: :ok
  end
end

defmodule BezgelorWorld.Scripts.ShipsideDelivery.Goods do
  @moduledoc """
  The goods of Shipside Delivery (`BezgelorWorld.Scripts.ShipsideDelivery`): Fuel Barrel (45444), Cell
  Generator (45447) and Aerial Relay (45450), placed by `designed_scenery.json`. A player running the
  challenge picks one up by using it ("Picking Up", no spell of its own) and carries one at a time. It is
  gone for that player alone until their run ends, however it ends.
  """
  use BezgelorWorld.Script, creature: [45_444, 45_447, 45_450], name: "ShipsideDeliveryGoods"

  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.ShipsideDelivery

  # How often a good looks whether the run it was taken in is over (ms).
  @look_ms 1_000

  @taken "Bring the goods to the Delivery Plans."
  @full "You can carry only one of the goods at a time. Bring it to the Delivery Plans."

  # `taken`: player => the end of the run they took this one in, which is another for each run.
  @impl true
  def on_load(_ctx),
    do:
      {[{:set_flags, :self, %{passive: true, stationary: true, invulnerable: true}}],
       %{taken: %{}}}

  @impl true
  def on_activate(%{guid: player}, %{creature_id: good}, kind, ctx)
      when kind in [:plain, :activate] do
    s = Context.state(ctx)
    run = Context.challenge(ctx, player, ShipsideDelivery.challenge())

    cond do
      run == nil or s.taken[player] == run.ends_at ->
        :ok

      ShipsideDelivery.carrying(ctx, player) != nil ->
        [line(player, @full)]

      true ->
        {[
           {:apply_aura, player, Map.fetch!(ShipsideDelivery.goods(), good)},
           {:hide_from, player, :self},
           {:timer, {:back, player}, @look_ms, run.ends_at},
           line(player, @taken)
         ], %{s | taken: Map.put(s.taken, player, run.ends_at)}}
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer({:back, player}, ends_at, ctx) do
    s = Context.state(ctx)

    case Context.challenge(ctx, player, ShipsideDelivery.challenge()) do
      %{ends_at: ^ends_at} ->
        [{:timer, {:back, player}, @look_ms, ends_at}]

      _ ->
        {[{:show_to, player, :self}], %{s | taken: Map.delete(s.taken, player)}}
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp line(player, text), do: {:packet, player, ServerChat.system(text)}
end

defmodule BezgelorWorld.Scripts.BotsCantSwim do
  @moduledoc """
  "Bots Can't Swim" (4528, Algoroc, Coldwater Gulch): what a Protostar Minebot (16649) on the bottom of the lake does once
  a player has started its protocol (Spell4 51755 "Water Extraction Protocol", 3 s).

  A recording of the live game shows five of them (https://www.youtube.com/watch?v=VULJ704FuK4&t=1731, 2018-10-29), a
  second one five more (https://www.youtube.com/watch?v=46Jcn6LOS1M&t=4066, 2016-09-11): as the cast ends the bot says
  "Anti-submersion protocols initiated." and spins in bubbles with its arms out, which are the visuals of 51755 itself; 5.1 s
  later it shoots straight up, about 10 m a second (the runLand of its Creature2ModelInfo 2885). The player's target frame
  shows the last bot until 8.2 s after its cast, 30 m of climbing.

  It goes for everybody, and is back after the respawn time of its rank. While it spins it answers nobody: the
  use counted for the player, and SetBusy, a row of 51755, keeps the others off (docs/design/designed-values.md, "The Minebots of
  Coldwater Gulch").

  The air tanks beside the bots are `BezgelorWorld.Zone.AirCircles`'.
  """
  use BezgelorWorld.Script, map: 51

  alias BezgelorProtocol.Packets.World.ServerUnitInUse
  alias BezgelorWorld.Script.Context

  @bot 16_649
  # LocalizedText "Anti-submersion protocols initiated."
  @line 151_868
  @spins_ms 5_100
  @climbs_ms 3_000
  @climb 30.0

  @doc "The bot's Creature2 id."
  def bot, do: @bot

  @impl true
  def on_load(_ctx), do: {[], MapSet.new()}

  @impl true
  def on_activate(%{guid: player}, %{creature_id: @bot, guid: bot}, :activate, ctx) do
    leaving = Context.state(ctx)

    if not MapSet.member?(leaving, bot) and Context.quest_unit_counted?(ctx, player, bot) do
      {[
         {:keep_used, player, bot},
         # (its prompt and its cog go: the client takes a unit in use for one that cannot be activated)
         {:packet, :players, %ServerUnitInUse{unit_id: bot, in_use: true}},
         {:say, bot, {:text_id, @line}},
         {:timer, {:climb, bot}, @spins_ms}
       ], MapSet.put(leaving, bot)}
    else
      :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer({:climb, bot}, _data, ctx) do
    case Context.creature(ctx, bot) do
      %{position: {x, y, z} = from, rotation: {yaw, _, _}} ->
        # (upright, and turned as it stood: it looks at a point ahead of it on its own height)
        ahead = fn height -> {x - :math.sin(yaw), height, z - :math.cos(yaw)} end
        top = y + @climb

        [
          {:pose, bot, [{0, from, ahead.(y)}, {@climbs_ms, {x, top, z}, ahead.(top)}], :still},
          {:timer, {:gone, bot}, @climbs_ms}
        ]

      nil ->
        {[], MapSet.delete(Context.state(ctx), bot)}
    end
  end

  def on_timer({:gone, bot}, _data, ctx),
    do: {[{:leave, bot}], MapSet.delete(Context.state(ctx), bot)}

  def on_timer(_name, _data, _ctx), do: :ok
end

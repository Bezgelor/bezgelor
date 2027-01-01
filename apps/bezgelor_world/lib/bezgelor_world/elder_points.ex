defmodule BezgelorWorld.ElderPoints do
  @moduledoc """
  Elder Points: what a level 50 character gets where others get experience, and the Elder Gems they pay.

    * **The price of a gem and the weekly limit** are the client's (GameFormula 645): its level 50 bar is
      drawn from the same row. Points past the limit are lost.
    * **The week** starts at the server's weekly reset (`BezgelorWorld.Instances.Rules.reset_at/2`).
    * **A GM's grant** (ExpReason 1) gives none.

    * **A kill** gives what `BezgelorWorld.KillExperience.for_elder_points/4` says.

  The sum is `BezgelorCore.ElderPoints`; points and gems are saved together
  (`BezgelorDb.Inventory.add_elder_points/4`). Rested points, the Signature bonus and the cash past the
  limit are not given yet.
  """

  alias BezgelorCore.WallClock
  alias BezgelorData.Store

  alias BezgelorProtocol.{Connection, PacketWriter}

  alias BezgelorProtocol.Packets.World.{
    ServerCombatReward,
    ServerElderPoints,
    ServerElderPointsLimitReached
  }

  alias BezgelorWorld.Account.OmniBits

  require Logger

  @formula 645
  # CurrencyType 3
  @elder_gems 3

  @doc "CurrencyType of the Elder Gems."
  def elder_gems, do: @elder_gems

  @doc "The client's price of a gem and weekly limit; nil when its table has neither."
  @spec rules() :: BezgelorCore.ElderPoints.rules() | nil
  def rules do
    case Store.get_game_formula(@formula) do
      {:ok, %{dataint0: per_gem, dataint01: limit}} when per_gem > 0 and limit > 0 ->
        %{per_gem: per_gem, weekly_limit: limit}

      _ ->
        nil
    end
  end

  @doc "When the week that `now` is in began."
  @spec week_start(DateTime.t()) :: DateTime.t()
  def week_start(now \\ WallClock.now()), do: OmniBits.week_start(now)

  @doc """
  What the client is told of a gain (`BezgelorDb.Inventory.add_elder_points/4`): the points, the new gem total
  when a gem was paid, and that the weekly limit is reached. Nothing when nothing was gained.
  """
  @spec packets(map()) :: [struct()]
  def packets(%{gained: 0}), do: []

  def packets(earned) do
    [%ServerElderPoints{gained: earned.gained, points: earned.points, weekly: earned.weekly}] ++
      if(earned.gems > 0,
        do: [ServerCombatReward.currency(@elder_gems, earned.elder_gems)],
        else: []
      ) ++
      if(earned.limit_reached, do: [%ServerElderPointsLimitReached{}], else: [])
  end

  @doc """
  A kill's points are stored (`BezgelorWorld.Quest.Store.queue_elder_points/5`): tell the player, on `connection`
  (nil: nobody to tell), and the event stream of the gems.
  """
  @spec told(integer(), pid() | nil, map()) :: :ok
  def told(character_id, connection, earned) do
    if connection do
      for %module{} = packet <- packets(earned) do
        {:ok, writer} = module.write(packet, PacketWriter.new())
        Connection.send_packet(connection, module.opcode(), PacketWriter.to_binary(writer))
      end
    end

    BezgelorWorld.EconomyEvents.currency(
      character_id,
      @elder_gems,
      earned.gems,
      earned.elder_gems,
      :kill
    )
  end

  @doc """
  The two values of ServerPlayerCreate the client starts its level 50 bar with. Zeros when the database can't
  say, so that entering the world never fails over it.
  """
  @spec login(integer()) :: %{
          elder_points: non_neg_integer(),
          daily_elder_points: non_neg_integer()
        }
  def login(character_id) do
    %{points: points, weekly: weekly} =
      BezgelorDb.Inventory.elder_points(character_id, week_start())

    %{elder_points: points, daily_elder_points: weekly}
  rescue
    error ->
      Logger.error(
        "[ElderPoints] not read for character #{character_id}: #{Exception.message(error)}"
      )

      %{elder_points: 0, daily_elder_points: 0}
  end
end

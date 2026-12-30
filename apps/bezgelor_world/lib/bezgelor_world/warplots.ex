defmodule BezgelorWorld.Warplots do
  @moduledoc """
  Warplots: the fortress of a warparty (guild type 3), on the connection's side.

  ## A warparty's own warplot

  Every warparty has one warplot, made the first time a member goes there: HousingPropertyInfo 96 on world 1940
  (WarplotSkyMap), nine plots, the foundation plug on the first. It is a residence whose owner is the warparty
  (`residences.guild_owner_id`, no `owner_id`), so what a residence already has serves it: one instance per warplot
  (`BezgelorWorld.Instances`, owner `{:residence, id}`), the zone's `Zone.HousingHooks` that loads and writes it, and
  the client's own housing windows. The client calls a residence its warparty's when the residence names the warparty
  as its guild, and then offers the warplot's Landscape window with prices in War Coins.

  Who may do what there is the warparty rank's permissions (`Warplots.Rules`), not a relation of the housing kind: a
  warplot has no owner, no neighbours and no privacy setting. Only members enter.

  ## Ways in and out

  The Recall menu's Warplot (Spell4 42408, `recall/2`) and `/c warplot`; the Return Portal and the warplot's services
  stand in the arrival room (`Zone.WarplotServices`). Leaving goes back to where the player came from, as from a house.

  A warplot battle is another world (1610) with a copy of both sides' plots; it is not a residence's instance.
  """

  alias BezgelorData.Housing, as: HousingData
  alias BezgelorData.Warplots, as: Data
  alias BezgelorDb.Housing, as: HousingDb
  alias BezgelorDb.Warplots, as: Db
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Guild.Bank
  alias BezgelorWorld.Guild.Manager, as: Guilds
  alias BezgelorWorld.Housing
  alias BezgelorWorld.Housing.PlugPayment
  alias BezgelorWorld.Instances
  alias BezgelorWorld.Matching.Rules, as: MatchRules
  alias BezgelorWorld.Social.Presence
  alias BezgelorWorld.Warplots.Rules

  require Logger

  # Guild type 3: a warparty.
  @warparty 3

  @doc "The guild type of a warparty."
  def guild_type, do: @warparty

  @doc "The character's warparty (the guild mirror's view), or nil."
  @spec warparty(integer() | nil) :: map() | nil
  def warparty(character_id) when is_integer(character_id),
    do: Guilds.guild_of_type(character_id, @warparty)

  def warparty(_), do: nil

  @doc """
  What a character is to the warplot of warparty `guild_id`: `{:warparty, permissions}` (its rank's mask), or
  `:visitor` for anyone else. The relation `Housing.Rules` answers with for a warplot.
  """
  @spec relation(integer(), integer()) :: {:warparty, non_neg_integer()} | :visitor
  def relation(guild_id, character_id) do
    case Guilds.guild(guild_id) do
      %{permissions: %{^character_id => mask}} -> {:warparty, mask}
      _ -> :visitor
    end
  end

  # -- the warplot ------------------------------------------------------------------------

  @doc "The warplot of a warparty, made when it has none: `{:ok, residence}` or `{:error, :database}`."
  @spec ensure(map()) :: {:ok, struct()} | {:error, atom()}
  def ensure(%{id: guild_id, name: name}) do
    case safe(fn -> Db.get_by_guild(guild_id) end) || create(guild_id, name) do
      %{id: _} = residence -> {:ok, residence}
      _ -> {:error, :database}
    end
  end

  defp create(guild_id, name) do
    case safe(fn -> Db.create(guild_id, Rules.new_warplot(name), Rules.default_plots()) end) do
      {:ok, residence} ->
        Logger.info("[Warplot] warplot #{residence.id} made for #{name} (#{guild_id})")
        residence

      other ->
        Logger.warning(
          "[Warplot] could not make the warplot of #{name} (#{guild_id}): #{inspect(other, limit: 5)}"
        )

        nil
    end
  end

  @doc """
  Where a character's warplot is, as a teleport location: `{:ok, location}`, `{:error, :no_warparty}`, or
  `{:error, reason}` when it can't be entered now.
  """
  @spec destination(integer() | nil) :: {:ok, map()} | {:error, atom()}
  def destination(character_id) do
    with %{} = guild <- warparty(character_id) || {:error, :no_warparty},
         false <- busy?(guild.id) && {:error, :queued},
         {:ok, residence} <- ensure(guild) do
      {:ok, entrance(residence)}
    end
  end

  @doc "The arrival point of a warplot (its property's WorldLocation2, 33015), keyed to its instance."
  @spec entrance(map()) :: map()
  def entrance(residence), do: Housing.entrance(residence)

  @doc "Take the connection's player to its warparty's warplot. Returns `{packets, state}`."
  @spec enter(map(), atom()) :: {list(), map()}
  def enter(state, reason) do
    character = state.session_data[:character]

    with {:ok, location} <- destination(character.id),
         {:ok, packets, state} <- BezgelorProtocol.Teleport.teleport_to(state, location) do
      Logger.info("[Warplot] #{character.name} goes to their warplot (#{reason})")
      {packets, state}
    else
      {:error, why} ->
        Logger.warning("[Warplot] #{character.name} can't go to a warplot: #{why}")
        {[Housing.encode(ServerChat.system(refusal(why)))], state}

      {:error, why, packets, state} ->
        Logger.warning("[Warplot] #{character.name} can't go to a warplot: #{inspect(why)}")
        {packets ++ [Housing.encode(ServerChat.system(refusal(why)))], state}
    end
  end

  @doc "What a player is told when it can't go to a warplot."
  @spec refusal(atom()) :: String.t()
  def refusal(:no_warparty), do: "You have no warparty."

  def refusal(:queued),
    do: "Your warparty is queued for a battle: its warplot is closed until the battle is over."

  def refusal(_), do: "You can't go to your warplot right now."

  @doc "The Recall menu's Warplot ran for player `guid` in a zone: its connection teleports it."
  @spec recall(map(), non_neg_integer()) :: :ok
  def recall(state, guid) do
    with %{character: %{id: cid, name: name}, connection: connection} = info <-
           state.player_info[guid] do
      case if(info[:ghost], do: {:error, :dead}, else: destination(cid)) do
        {:ok, location} ->
          Logger.info("[Warplot] #{name} recalls to their warplot")
          send(connection, {:teleport_to, location})

        {:error, reason} ->
          Logger.warning("[Warplot] #{name}: recall to the warplot refused (#{reason})")
          tell(connection, refusal(reason))
      end
    end

    :ok
  end

  # -- instances --------------------------------------------------------------------------

  @doc """
  The instance request of a warplot (`BezgelorWorld.Instances`): keyed by the warplot the location names, else by the
  one of the player's warparty, and not counted against the instance creation limit. `{:error, reason}` for a player
  who has none, or who is no member and no GM.
  """
  @spec instance_request(map(), map()) :: {:ok, map()} | {:error, atom()}
  def instance_request(req, opts) do
    with {:ok, owner} <- owner(req.character_id, Map.get(opts, :owner)) do
      {:ok, req |> Map.put(:owner, owner) |> Map.put(:bypass_limit, true)}
    end
  end

  defp owner(character_id, {:residence, id} = owner) do
    with %{guild_owner_id: guild_id} when is_integer(guild_id) <-
           safe(fn -> HousingDb.get(id) end),
         true <-
           match?({:warparty, _}, relation(guild_id, character_id)) or Housing.gm?(character_id) do
      {:ok, owner}
    else
      _ -> {:error, :no_warparty}
    end
  end

  defp owner(character_id, _none) do
    with %{} = guild <- warparty(character_id) || {:error, :no_warparty},
         {:ok, %{id: id}} <- ensure(guild),
         do: {:ok, {:residence, id}}
  end

  @doc """
  Where a character that logged out in a warplot appears (`BezgelorWorld.Instances.login_spawn/2`): in its warparty's
  warplot, at its saved position, or, no longer in a warparty, where it came from. `{spawn, session_changes}`.
  """
  @spec login_spawn(map(), map()) :: {map(), map()}
  def login_spawn(character, spawn) do
    residence =
      with %{} = guild <- warparty(character.id),
           {:ok, residence} <- ensure(guild) do
        residence
      else
        _ -> nil
      end

    Housing.log_into(character, spawn, residence, :warplot_home)
  end

  # -- War Coins --------------------------------------------------------------------------

  @doc """
  Take what a plug costs and run `write` in one transaction: the War Coins from warparty `guild_id`, a kit from its bank
  or, what the bank lacks, from the bags of `character_id` (`Housing.PlugPayment.charge/4`, whose answers these are).
  Every member online sees the new amount.
  """
  @spec charge(integer(), integer(), map(), (-> :ok | {:error, term()}), atom()) ::
          {:ok, term(), [struct()]} | {:error, term()}
  def charge(guild_id, character_id, %{war_coins: coins} = charges, write, what) do
    {banked, charges} = from_bank(guild_id, charges)

    both = fn ->
      with {:ok, left} <- Db.adjust_war_coins(guild_id, -coins),
           :ok <- write.() do
        {:ok,
         {:left, left,
          Enum.flat_map(banked, fn {item, n} -> Bank.take!(guild_id, item, n, character_id) end)}}
      end
    end

    case PlugPayment.charge(character_id, charges, both, what) do
      {:ok, {:left, left, tab_packets}, packets} ->
        Logger.info(
          "[Warplot] #{coins} War Coins of warparty #{guild_id} for a plug (#{what}): #{left} left"
        )

        Guilds.bank_changed(guild_id, %{war_coins: left, tab_packets: tab_packets})
        {:ok, :ok, packets}

      {:error, :insufficient} ->
        {:error, :cannot_afford}

      other ->
        other
    end
  end

  # The items of a price that the warparty's bank has, `[{item, count}]`, and the charges without them.
  defp from_bank(guild_id, %{items: items} = charges) do
    rows = if items == %{}, do: [], else: BezgelorDb.Guilds.bank_items(guild_id, 0)

    banked =
      for {item, need} <- items,
          have = Enum.sum(for(%{item_id: ^item, quantity: n} <- rows, do: n)),
          have > 0,
          do: {item, min(have, need)}

    paid = Map.new(banked)

    left =
      for {item, need} <- items,
          short = need - Map.get(paid, item, 0),
          short > 0,
          into: %{},
          do: {item, short}

    {banked, %{charges | items: left}}
  end

  @doc "Give a warparty War Coins, or take them: `{:ok, amount it has}` or `{:error, :insufficient}`. Its members are told."
  @spec add_war_coins(integer(), integer()) :: {:ok, non_neg_integer()} | {:error, atom()}
  def add_war_coins(guild_id, delta) do
    with {:ok, total} <- Db.adjust_war_coins(guild_id, delta) do
      Guilds.bank_changed(guild_id, %{war_coins: total})
      {:ok, total}
    end
  end

  # -- battles ----------------------------------------------------------------------------

  @doc """
  Can a battle be queued for? `:open`, `:closed` (the operator's setting, `Rules.battles_open?/0`) or `{:missing, files}`:
  without the extracted tables no plug can be put up, and the battle would never end, so none is made whatever the
  setting (`Matching.Data.available?/1`). The warplots themselves are open either way, and a GM can start a battle while
  the queue is closed (`/c warplot battle`).
  """
  @spec battles() :: :open | :closed | {:missing, [String.t()]}
  def battles do
    case Data.missing() do
      [] -> if Rules.battles_open?(), do: :open, else: :closed
      files -> {:missing, files}
    end
  end

  @doc """
  Whom a queue request for a warplot battle is for: `{:ok, guild id}` of the sender's warparty, `{:ok, nil}` for a
  mercenary (the client's checkbox) and for every other match type, or `{:error, result}` (`Matching.Result`).

  Queueing the warparty asks for the rank permission the client's button asks for, for a group of its members only, and
  for ten of them online (`Rules.queue_members/0`; not asked of a GM). Every member who queues for it plays on its side.
  While the battles are not open (`battles/0`) every request for one is refused, a mercenary's and a GM's too.
  """
  @spec queue_for(non_neg_integer(), non_neg_integer() | nil, integer(), [integer()]) ::
          {:ok, integer() | nil} | {:error, atom()}
  def queue_for(match_type, flags, character_id, members) do
    with true <- MatchRules.warplot?(match_type),
         closed when closed != :open <- battles() do
      Logger.info("[Warplot] character #{character_id} can't queue: the battles are not open (#{inspect(closed)})")
      # (Text 359337: the client's refusal without a reason, as for a map the server can't run.)
      {:error, :unable_to_queue}
    else
      _open -> side_for(match_type, flags, character_id, members)
    end
  end

  defp side_for(match_type, flags, character_id, members) do
    mercenary? = Bitwise.band(flags || 0, MatchRules.flag(:as_mercenary)) != 0

    if not MatchRules.warplot?(match_type) or mercenary? do
      {:ok, nil}
    else
      with %{} = guild <- warparty(character_id) || {:error, :invalid_team_member},
           true <-
             Rules.may?(relation(guild.id, character_id), :queue_warparty) ||
               {:error, :privilege_restricted},
           true <-
             Enum.all?(members, &match?({:warparty, _}, relation(guild.id, &1))) ||
               {:error, :invalid_team_member},
           true <-
             (enough_online?(guild) or Housing.gm?(character_id)) || {:error, :unable_to_queue},
           {:ok, _warplot} <- ensure(guild) do
        {:ok, guild.id}
      else
        {:error, :database} -> {:error, :unable_to_queue}
        refused -> refused
      end
    end
  end

  defp enough_online?(guild),
    do: Enum.count(guild.members, &(Presence.get(&1) != nil)) >= Rules.queue_members()

  @doc "Is the warparty queued for a battle, or in one? Its warplot can't be changed or entered meanwhile."
  @spec busy?(integer()) :: boolean()
  def busy?(guild_id) do
    BezgelorWorld.Matching.Manager.warparty_busy?(guild_id) == true
  catch
    :exit, _ -> false
  end

  @doc "The warparty is queued: who stands on its warplot is sent off it. Called by the group finder, so only a message."
  @spec queued(integer()) :: :ok
  def queued(guild_id) do
    for pid <- running(), do: send(pid, {:housing, {:warparty_queued, guild_id}})
    :ok
  end

  # -- the warparty changes ---------------------------------------------------------------

  @doc """
  Warparty `guild_id` changed (a member left, a rank's permissions, disbanded): its running warplot tells its players
  what they may do and sends out who no longer belongs. Called by the guild process, so it only sends a message.
  """
  @spec warparty_changed(integer()) :: :ok
  def warparty_changed(guild_id) do
    for pid <- running(), do: send(pid, {:housing, {:warparty_changed, guild_id}})
    :ok
  end

  # The zones of the running warplots. (Straight from the registry: the guild process must not wait for the instances'.)
  defp running do
    world = Data.home_world()
    Registry.select(BezgelorWorld.ZoneRegistry, [{{{world, :_}, :"$1", :_}, [], [:"$1"]}])
  rescue
    ArgumentError -> []
  end

  @doc "Is a residence (a row or a loaded one) a warplot?"
  @spec warplot?(map() | nil) :: boolean()
  def warplot?(%{guild_owner_id: id}) when is_integer(id), do: true
  def warplot?(_), do: false

  @doc "The world warplots stand on, with a fallback for a data folder without the property."
  @spec world_id() :: pos_integer()
  def world_id do
    case HousingData.entrance(Data.home_property()) do
      %{world_id: world} -> world
      _ -> Data.home_world()
    end
  end

  @doc "Out of the warplot, back where the player came from (connection process). As `Instances.exit_instance/2`."
  def leave(state, reason), do: Instances.exit_instance(state, reason)

  defp tell(connection, text) do
    {opcode, payload} = Housing.encode(ServerChat.system(text))
    BezgelorProtocol.Connection.send_packet(connection, opcode, payload)
  end

  defp safe(fun) do
    fun.()
  rescue
    error ->
      Logger.warning("[Warplot] #{Exception.message(error)}")
      nil
  catch
    :exit, reason ->
      Logger.warning("[Warplot] #{inspect(reason, limit: 5)}")
      nil
  end
end

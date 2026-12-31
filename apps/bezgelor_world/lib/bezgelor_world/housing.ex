defmodule BezgelorWorld.Housing do
  @moduledoc """
  Housing (NexusForever `Game/Housing`, `ResidenceInstancedMap`,
  `ResidenceMapInstance` and `Handler/Housing`, completed where NF stops).

  Every character of level `min_level/0` (14) or more owns a residence: the
  private sky plot (HousingPropertyInfo 35, world 1229 HousingAlgorocSky),
  created the first time it is needed (NexusForever creates it on the first
  teleport there). Owning one is the unlock: the ways home ask for the residence,
  not for the level, so what a player does makes one only from that level on
  (`own_residence/2`). A residence is an instanced map (`BezgelorWorld.Instances`,
  owner `{:residence, id}`): one zone instance per residence, which its owner
  and visitors join, created on demand and unloaded 600 s after it empties.
  While it runs the zone instance owns the residence's state
  (`BezgelorWorld.Zone.HousingHooks`); this module is the connection side: it
  finds and creates residences, sends players to them (the recall menu's
  House, the Stuck window's Home, ClientHousingVisit, ClientHousingTakeMeHome,
  `/c house`, the admin portal), checks privacy, and routes requests to the
  residence's zone (or to the database when it isn't running).

  Neighbours and roommates are `BezgelorWorld.Housing.Neighbours`.
  """

  @compile {:no_warn_undefined, [BezgelorProtocol.Teleport]}

  alias BezgelorData.Housing, as: Data
  alias BezgelorDb.Housing, as: Db
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.Housing, as: P
  alias BezgelorWorld.Housing.{Plugs, Residence, Rules}
  alias BezgelorWorld.Instances.Manager

  require Logger

  @doc "The world of an individual residence (HousingPropertyInfo 35: 1229)."
  @spec world_id() :: non_neg_integer()
  def world_id, do: Data.property_world(Data.residence_property()) || 1229

  @doc """
  The level from which a character owns a residence (`config :bezgelor_world,
  :housing_min_level`, designed 14: housing opened at level 14 in retail).
  """
  @spec min_level() :: non_neg_integer()
  def min_level, do: Application.get_env(:bezgelor_world, :housing_min_level, 14)

  # -- residences ---------------------------------------------------------------------

  @doc "A character's residence row, or nil."
  @spec residence_of(integer()) :: struct() | nil
  def residence_of(character_id), do: safe(fn -> Db.get_by_owner(character_id) end)

  @doc """
  What a character's home counts for already, told to its progression as its tracker starts: the plugs and houses it has
  placed and its neighbours, for one who had them before achievements counted them. Retail checked its achievements at
  login too (patch notes of 2015-02-03). Counting them again changes nothing.
  """
  @spec count_home(integer()) :: :ok
  def count_home(character_id) do
    with %{id: rid, placed_plugs: plugs} <- residence_of(character_id) do
      if plugs != [], do: BezgelorWorld.Progress.publish(character_id, {:housing_plugs, plugs, length(plugs)})

      if (safe(fn -> Db.neighbour_count(rid) end) || 0) > 0,
        do: BezgelorWorld.Progress.publish(character_id, {:housing_neighbour})
    end

    :ok
  end

  @doc """
  A character's residence, created if it has none (NexusForever
  `GlobalResidenceManager.CreateResidence`): `{:ok, residence}` or
  `{:error, reason}`. `character` needs `id` and `name`. At any level: for a GM,
  an admin and a teleport to the residence world; what a player asks for goes
  through `own_residence/2`.
  """
  @spec ensure_residence(map()) :: {:ok, struct()} | {:error, term()}
  def ensure_residence(%{id: cid, name: name}, reason \\ :command) do
    case residence_of(cid) do
      %{} = residence ->
        {:ok, residence}

      nil ->
        property = Data.residence_property()

        attrs =
          Map.merge(Rules.default_remodel(), %{
            property_info_id: property,
            name: Rules.default_name(name),
            privacy_level: 0
          })

        case safe(fn -> Db.create(cid, attrs, Rules.default_plots(property)) end) do
          {:ok, residence} ->
            Logger.info("[Housing] created residence #{residence.id} for #{name} (#{cid})")

            Bezgelor.Events.emit(:housing_claimed, %{
              character_id: cid,
              residence_id: residence.id,
              property_info_id: property,
              reason: reason
            })

            {:ok, residence}

          other ->
            Logger.warning(
              "[Housing] could not create a residence for #{name}: #{inspect(other)}"
            )

            {:error, :database}
        end
    end
  end

  @doc """
  The residence a character owns, created from `min_level/0` on: `{:ok, residence}`, or
  `{:error, :no_residence}` below that level without one (a residence made before it, by a
  GM, is the character's all the same). `character` needs `id`, `name` and `level`.
  """
  @spec own_residence(map(), atom()) :: {:ok, struct()} | {:error, term()}
  def own_residence(character, reason \\ :command) do
    if (Map.get(character, :level) || 1) >= min_level() do
      ensure_residence(character, reason)
    else
      case residence_of(character.id) do
        nil -> {:error, :no_residence}
        residence -> {:ok, residence}
      end
    end
  end

  @doc """
  The residence a character logs in with (for ServerHousingBasics): its own,
  created when it reaches `min_level/0`; nil below.
  """
  @spec login_residence(map()) :: struct() | nil
  def login_residence(character) do
    case own_residence(character, :level) do
      {:ok, residence} -> residence
      _ -> nil
    end
  end

  @doc "Does the character (by id) have GM rights (`characters.teleport`)?"
  @spec gm?(integer()) :: boolean()
  def gm?(character_id) do
    with %{account_id: account_id} <-
           safe(fn -> BezgelorDb.Characters.get_character(character_id) end) do
      safe(fn -> BezgelorDb.Authorization.has_permission?(account_id, "characters.teleport") end) ==
        true
    else
      _ -> false
    end
  end

  # -- where a residence is -----------------------------------------------------------

  @doc """
  The teleport location of a residence's entrance (its property's
  WorldLocation2, NexusForever `ResidenceEntrance`), keyed to the residence's
  instance.
  """
  @spec entrance(struct() | map()) :: map()
  def entrance(residence) do
    property = Map.get(residence, :property_info_id) || Data.residence_property()

    base =
      Data.entrance(property) ||
        %{
          world_id: world_id(),
          zone_id: 0,
          position: {1573.51, -707.93, 1322.66},
          rotation: {0.0, 0.0, 0.0}
        }

    Map.put(base, :instance, %{owner: {:residence, residence.id}})
  end

  @doc """
  The residence world's instance request (`BezgelorWorld.Instances`): the
  instance is keyed by the residence (the location's `owner`, else the
  player's own residence) and isn't counted against the instance creation
  limit.
  """
  @spec instance_request(map(), map()) :: map()
  def instance_request(%{kind: kind} = req, opts) when kind in [:residence, :community] do
    owner =
      case Map.get(opts, :owner) do
        {:residence, _} = owner ->
          owner

        _ ->
          case ensure_residence(%{id: req.character_id, name: character_name(req.character_id)}) do
            {:ok, r} -> {:residence, r.id}
            _ -> nil
          end
      end

    req |> Map.put(:owner, owner) |> Map.put(:bypass_limit, true)
  end

  def instance_request(req, _opts), do: req

  defp character_name(character_id) do
    case safe(fn -> BezgelorDb.Characters.get_character(character_id) end) do
      %{name: name} -> name
      _ -> "Character #{character_id}"
    end
  end

  @doc "The running zone instance of a residence, or nil."
  @spec zone(integer()) :: pid() | nil
  def zone(residence_id) do
    case Manager.call({:bound, {:residence, residence_id}, world_id()}) do
      %{key: key} -> BezgelorWorld.ProcessLookup.whereis(BezgelorWorld.ZoneRegistry, key)
      _ -> nil
    end
  end

  @doc "Call a residence's running zone (`Zone.HousingHooks.call/2`); `{:error, :not_running}` when none runs."
  @spec call_zone(integer(), term()) :: term()
  def call_zone(residence_id, request) do
    case zone(residence_id) do
      nil -> {:error, :not_running}
      pid -> GenServer.call(pid, {:housing, request}, 10_000)
    end
  catch
    :exit, _ -> {:error, :not_running}
  end

  @doc """
  Where Recall - House takes a character: its residence's entrance
  (`BezgelorWorld.Recall.house_destination/1`), or `{:error, :no_residence}`.
  """
  @spec house_destination(integer() | nil) :: {:ok, map()} | {:error, atom()}
  def house_destination(character_id) when is_integer(character_id) do
    case residence_of(character_id) do
      nil -> {:error, :no_residence}
      residence -> {:ok, entrance(residence)}
    end
  end

  def house_destination(_), do: {:error, :no_residence}

  @doc """
  Where a character that logged out in a residence world appears (from
  `BezgelorWorld.Instances.login_spawn/2`): the residence it was in if it
  still may visit it and its owner doesn't ignore it (that residence's
  instance, started again if it had unloaded), else its own residence (NexusForever
  `ResidenceMapInstance.GetPlayerReturnLocation`), at its saved position
  (every residence has the same layout), else, owning none, where it came from.
  `{spawn, session_changes}`.
  """
  @spec login_spawn(map(), map()) :: {map(), map()}
  def login_spawn(character, spawn) do
    ret = safe(fn -> BezgelorDb.Instances.get_return(character.id) end)

    visited =
      with %{instance_world_id: w, instance_id: id} when is_integer(id) <- ret,
           true <- w == spawn.world_id,
           %{owner: {:residence, rid}} <- instance_at({w, id}),
           %{} = r <- safe(fn -> Db.get(rid) end),
           true <- may_visit?(r, character),
           false <- ignored_by_owner?(r, character.id) and not gm?(character.id) do
        r
      else
        _ -> nil
      end

    residence = visited || elem(own_residence(character), 1)

    case residence do
      %{id: rid} ->
        req = %{
          character_id: character.id,
          group_id: nil,
          world_id: spawn.world_id,
          kind: :residence,
          difficulty: 0,
          prime_level: 0,
          rally: false,
          max_players: BezgelorWorld.Instances.Rules.max_players(spawn.world_id),
          lockout: :none,
          owner: {:residence, rid},
          bypass_limit: true
        }

        case Manager.call({:resolve, req}) do
          {:ok, instance} ->
            Logger.info("[Housing] #{character.name} logs back into residence #{rid}")

            {Map.merge(spawn, %{
               instance_id: instance.instance_id,
               instance: BezgelorWorld.Instances.Rules.settings(instance)
             }), %{instance_return: return_location(ret)}}

          {:error, reason} ->
            out_of_housing(character, spawn, ret, reason)
        end

      _ ->
        out_of_housing(character, spawn, ret, :no_residence)
    end
  end

  defp out_of_housing(character, spawn, ret, reason) do
    location =
      return_location(ret) || BezgelorWorld.Instances.default_return(spawn.world_id, character)

    Logger.info("[Housing] #{character.name} logs in out of housing (#{inspect(reason)})")
    {Map.merge(location, %{instance_id: 1, instance: nil}), %{}}
  end

  defp return_location(%{world_id: w, position: [x, y, z], rotation: [rx, ry, rz]} = ret),
    do: %{
      world_id: w,
      zone_id: ret.world_zone_id || 0,
      position: {x, y, z},
      rotation: {rx, ry, rz}
    }

  defp return_location(_), do: nil

  defp instance_at(key) do
    Enum.find(BezgelorWorld.Instances.list(), &(&1.key == key))
  end

  # -- privacy ------------------------------------------------------------------------

  @doc "May `character` enter residence `r` (a row or a loaded residence)?"
  @spec may_visit?(map(), map()) :: boolean()
  def may_visit?(r, %{id: character_id} = character) do
    owner = safe(fn -> BezgelorDb.Characters.get_character(r.owner_id) end)

    neighbours =
      case safe(fn -> Db.neighbour(r.id, character_id) end) do
        %{permission: _} = row -> %{character_id => row}
        _ -> %{}
      end

    relation =
      Rules.relation(
        %{
          owner_id: r.owner_id,
          owner_account_id: owner && owner.account_id,
          neighbours: neighbours
        },
        character
      )

    Rules.may_visit?(r.privacy_level, relation)
  end

  # -- sending players to residences (connection process) ------------------------------

  @doc """
  Teleport the connection's player to a residence's entrance (its own with
  `:own`). Returns `{packets, state}`.
  """
  @spec enter(map(), :own | integer() | struct(), atom()) :: {list(), map()}
  def enter(state, target, reason) do
    session = state.session_data
    character = session[:character]

    residence =
      case target do
        :own -> elem(ensure_residence(character), 1)
        %{id: _} = r -> r
        id when is_integer(id) -> safe(fn -> Db.get(id) end)
      end

    case residence do
      %{id: rid} = r ->
        Logger.info("[Housing] #{character.name} goes to residence #{rid} (#{reason})")

        case BezgelorProtocol.Teleport.teleport_to(state, entrance(r)) do
          {:ok, packets, state} ->
            {packets, state}

          {:error, why, packets, state} ->
            Logger.warning(
              "[Housing] #{character.name} could not go to residence #{rid}: #{inspect(why)}"
            )

            {packets ++ [result_packet(rid, character.name, 23)], state}
        end

      _ ->
        Logger.warning("[Housing] #{character.name}: no residence to go to (#{reason})")
        {[result_packet(0, character.name, 38)], state}
    end
  end

  @doc """
  ClientHousingVisit: visit a player's residence by name or by identity (a
  character's, or a residence's), if its privacy lets the player in
  (NexusForever has the privacy TODOs) and its owner doesn't ignore them.
  Returns `{packets, state}`.
  """
  @spec visit(map(), map()) :: {list(), map()}
  def visit(state, request) do
    character = state.session_data[:character]
    target = find_visit_target(request)

    cond do
      target == nil ->
        Logger.warning(
          "[Housing] #{character.name} visit #{inspect(request, limit: 6)}: no such residence"
        )

        # Neighbour_PlayerNotAHomeowner (5): the client's "doesn't own a residence".
        {[result_packet(0, request_name(request), 5)], state}

      not may_visit?(target, character) and not gm?(character.id) ->
        Logger.warning(
          "[Housing] #{character.name} may not visit residence #{target.id} (privacy #{target.privacy_level})"
        )

        {[result_packet(target.id, character.name, Rules.visit_refusal())], state}

      ignored_by_owner?(target, character.id) and not gm?(character.id) ->
        Logger.info("[Housing] #{character.name} may not visit residence #{target.id}: ignored")
        {[result_packet(target.id, owner_name(target), Rules.visit_ignored())], state}

      true ->
        enter(state, target, :visit)
    end
  end

  defp request_name(%{player_name: name}) when is_binary(name), do: name
  defp request_name(_), do: ""

  defp find_visit_target(%{player_name: name} = request) when is_binary(name) and name != "" do
    safe(fn -> Db.by_owner_name(name) end) || find_visit_target(%{request | player_name: ""})
  end

  # RequestRandomVisit and VisitNeighborResidence send a character identity
  # (the random list carries the owners' identities).
  defp find_visit_target(%{target: {_realm, id}}) when is_integer(id) and id > 0 do
    safe(fn -> Db.get_by_owner(id) end)
  end

  defp find_visit_target(_), do: nil

  # Ignored by the owner, who may be offline: the ignore list is read from the database when the one
  # in memory has no entry.
  defp ignored_by_owner?(%{owner_id: owner}, character_id) when is_integer(owner),
    do: safe(fn -> BezgelorWorld.Social.Friends.on_ignore_list?(owner, character_id) end) == true

  defp ignored_by_owner?(_residence, _character_id), do: false

  # The client puts the name in "Visit Failed: $1n is ignoring you."
  defp owner_name(%{owner_id: owner}) do
    case safe(fn -> BezgelorDb.Friendships.character(owner) end) do
      %{name: name} -> name
      _ -> ""
    end
  end

  @doc """
  ClientHousingTakeMeHome: from another residence back to the player's own. A player who
  owns none stays and is told (`not_a_homeowner/0`).
  """
  @spec take_me_home(map()) :: {list(), map()}
  def take_me_home(state) do
    character = state.session_data[:character]

    case own_residence(character) do
      {:ok, residence} ->
        enter(state, residence, :take_me_home)

      {:error, reason} ->
        Logger.warning(
          "[Housing] #{character.name} has no home to be taken to: #{inspect(reason)}"
        )

        {[not_a_homeowner()], state}
    end
  end

  @doc "ClientHousingRequestRandomResidenceList: up to 50 public residences (NexusForever)."
  @spec random_list(map()) :: list()
  def random_list(session) do
    rows = safe(fn -> Db.random_public(50, session[:character_id]) end) || []
    # The owner's identity: RequestRandomVisit sends it back (see find_visit_target/1).
    [%P.ServerHousingRandomResidenceList{residences: Enum.map(rows, &%{&1 | id: &1.owner_id})}]
  end

  @doc """
  ClientHousingRequestRandomCommunityList: the communities to visit, always none.
  No public community listing is kept (community housing is not built beyond
  entering one), so the visit window gets an empty list rather than no answer.
  """
  @spec random_community_list() :: list()
  def random_community_list, do: [%P.ServerHousingRandomCommunityList{communities: []}]

  @doc """
  ClientHousingVendorList: the plugs (FABkits and houses) the plug vendor
  offers: every HousingPlugItem not flagged internal (0x2), with its credit
  price (the Money rows of its HousingContributionInfo; `Housing.Plugs.cost/1`).
  """
  @spec vendor_list() :: list()
  def vendor_list do
    plugs =
      for plug <- Data.plugs(),
          Rules.vendor_plug?(plug),
          do: %{plug_item_id: plug.id, cost: Plugs.list_price(plug), flags: 0}

    [%P.ServerHousingVendorList{plugs: Enum.sort_by(plugs, & &1.plug_item_id), list_type: 0}]
  end

  @doc """
  ClientHousingResidencePrivacyLevel: the player's own residence's privacy
  (NexusForever: only from a residence map; here from anywhere). Through the
  residence's zone when it runs (which also sends visitors who may no longer
  stay out), else in the database. Returns packets for the player.
  """
  @spec set_privacy(map(), non_neg_integer()) :: list()
  def set_privacy(session, level) do
    character = session[:character]

    with true <- Rules.privacy_level?(level) || {:error, :invalid_level},
         %{id: rid} = r <- residence_of(character.id) || {:error, :no_residence} do
      case call_zone(rid, {:privacy, level}) do
        :ok ->
          []

        {:error, :not_running} ->
          safe(fn -> Db.update(rid, %{privacy_level: level}) end)
          Logger.info("[Housing] #{character.name} set residence #{rid} privacy to #{level}")

          Bezgelor.Events.emit(:housing_privacy_changed, %{
            character_id: character.id,
            residence_id: rid,
            level: level
          })

          [%P.ServerHousingBasics{residence_id: r.id, privacy_flags: Rules.privacy_flags(level)}]

        other ->
          Logger.warning("[Housing] #{character.name} privacy #{level}: #{inspect(other)}")
          []
      end
    else
      {:error, reason} ->
        Logger.warning("[Housing] #{character.name} privacy #{level} refused: #{reason}")
        [result_packet(0, character.name, 38)]
    end
  end

  @doc """
  ClientHousingRenameProperty: the player's own residence's name (the client
  sends it with its residence's identity; NexusForever's handler exists but
  was never registered). Through the residence's zone when it runs, else in
  the database. Returns packets for the player.
  """
  @spec rename(map(), {integer(), integer()}, String.t()) :: list()
  def rename(session, {_realm, target}, name) do
    character = session[:character]

    with {:ok, name} <- BezgelorWorld.Housing.Names.validate(name),
         %{id: rid} <- residence_of(character.id) || {:error, 38},
         true <- target in [0, rid] || {:error, 14} do
      case call_zone(rid, {:rename, name, character.name}) do
        :ok ->
          []

        {:error, :not_running} ->
          safe(fn -> Db.update(rid, %{name: name}) end)
          Logger.info("[Housing] #{character.name} renamed residence #{rid} to #{inspect(name)}")
          Bezgelor.Events.emit(:housing_renamed, %{character_id: character.id, residence_id: rid})
          []

        other ->
          Logger.warning("[Housing] #{character.name} rename: #{inspect(other)}")
          [result_packet(rid, character.name, 1)]
      end
    else
      {:error, code} ->
        Logger.warning(
          "[Housing] #{character.name} rename to #{inspect(name)} refused (result #{code})"
        )

        [result_packet(0, character.name, code)]
    end
  end

  def rename(session, _identity, name), do: rename(session, {0, 0}, name)

  @doc """
  ClientHousingAddItemToCrate: a decor item from the bags goes into the
  residence's crate (NexusForever: `ItemUse` then `DecorCreate`). The item is
  consumed only when the decor was added. A player who owns no residence yet keeps
  the item (`{:error, :no_residence}`). Returns `{:ok, packets}`.
  """
  @spec add_item_to_crate(map(), non_neg_integer()) :: {:ok, list()} | {:error, term()}
  def add_item_to_crate(session, item_guid) do
    case add_item_to_crate_packets(session, item_guid) do
      {:error, reason, _packets} -> {:error, reason}
      other -> other
    end
  end

  @doc """
  `add_item_to_crate/2`, but a refusal after the item was taken comes with the packets that tell the client
  what happened to it (the item deleted, then given back, possibly under a new guid):
  `{:error, reason, packets}`. A refusal before the item was touched is `{:error, reason}`.
  """
  @spec add_item_to_crate_packets(map(), non_neg_integer()) ::
          {:ok, list()} | {:error, term()} | {:error, term(), list()}
  def add_item_to_crate_packets(session, item_guid) do
    character = session[:character]
    model = BezgelorWorld.Inventory.load(character.id)

    with %{} = item <-
           BezgelorWorld.Inventory.get_item_by_guid(model, item_guid) || {:error, :no_item},
         decor_info_id when is_integer(decor_info_id) <-
           Data.item_decor(item.item_id) || {:error, :not_decor},
         {:ok, residence} <- own_residence(character),
         {:ok, model} <- consume_one(model, item),
         {:ok, packets} <- BezgelorWorld.Inventory.commit(model) do
      case add_decor(residence.id, decor_info_id, 1, :item, character.id) do
        {:ok, _} ->
          Logger.info(
            "[Housing] #{character.name} put item #{item.item_id} in the crate (decor #{decor_info_id})"
          )

          {:ok, packets}

        error ->
          {:error, error_reason(error), packets ++ give_back(character, item.item_id)}
      end
    end
  end

  # The item goes back to the bags, or by mail when they have filled up since.
  defp give_back(character, item_id) do
    model = BezgelorWorld.Inventory.load(character.id)

    with {:ok, model} <- BezgelorWorld.Inventory.add(model, item_id, 1, :housing),
         {:ok, packets} <- BezgelorWorld.Inventory.commit(model) do
      packets
    else
      {:error, refused} ->
        with {:error, reason} <-
               BezgelorWorld.Mail.send_system(character.id,
                 sender: {:name, "Housing"},
                 subject: "Your decor item",
                 message: "It could not be put in the crate, and your bags were full.",
                 items: [{item_id, 1}],
                 source: "housing"
               ) do
          Logger.error(
            "[Housing] could not give #{character.name} item #{item_id} back: " <>
              "#{inspect(refused)}, #{inspect(reason)}"
          )
        end

        []
    end
  end

  defp error_reason({:error, reason}), do: reason
  defp error_reason(other), do: other

  # One of the stack (NexusForever Inventory.ItemUse consumes a charge or one).
  defp consume_one(model, %{quantity: q} = item) when q > 1,
    do: {:ok, BezgelorWorld.Inventory.set_stack_count(model, item, q - 1, :housing)}

  defp consume_one(model, item),
    do: BezgelorWorld.Inventory.delete(model, {item.location, item.index}, :housing)

  @doc """
  Add crated decor to a residence (GM, admin, items): through its zone, or in
  the database. `source` (`:admin`, `:gm`, `:item`) and the acting character
  (if any) go into the `housing.decor_acquired` stream event.
  """
  @spec add_decor(integer(), non_neg_integer(), pos_integer(), atom(), integer() | nil) ::
          {:ok, non_neg_integer()} | {:error, term()}
  def add_decor(residence_id, decor_info_id, count, source \\ :admin, character_id \\ nil) do
    result = insert_decor(residence_id, decor_info_id, count)

    with {:ok, n} <- result do
      Bezgelor.Events.emit(:housing_decor_acquired, %{
        character_id: character_id,
        residence_id: residence_id,
        decor_info_id: decor_info_id,
        count: n,
        source: source
      })
    end

    result
  end

  defp insert_decor(residence_id, decor_info_id, count) do
    case call_zone(residence_id, {:grant_decor, decor_info_id, count}) do
      {:error, :not_running} ->
        cond do
          Data.decor(decor_info_id) == nil ->
            {:error, :unknown_decor}

          over_owned?(residence_id, count) ->
            {:error, :crate_full}

          true ->
            attrs =
              List.duplicate(Residence.decor_to_db(Residence.new_crated(decor_info_id)), count)

            case safe(fn -> Db.insert_decor(residence_id, attrs) end) do
              {:ok, rows} -> {:ok, length(rows)}
              _ -> {:error, :database}
            end
        end

      other ->
        other
    end
  end

  # The owner is looked up only past the limit every home has. A home the database does not give counts as full: the
  # caller may have taken an item for this, and gives it back on a refusal.
  defp over_owned?(residence_id, count) do
    over =
      safe(fn ->
        %{placed: placed, crated: crated} = Db.decor_counts(residence_id)
        total = placed + crated + count

        total > Rules.owned_limit() and
          Rules.over_owned?(residence_id |> Db.load() |> Residence.from_db(), total)
      end)

    over != false
  end

  @doc """
  Reset a residence's rows to a new residence's (decor deleted, or crated with
  `keep_decor: true`; default remodel, name and plots, nothing sown).
  """
  @spec reset_rows(integer(), String.t() | nil, keyword()) :: :ok | {:error, term()}
  def reset_rows(residence_id, owner_name, opts) do
    attrs =
      Map.merge(Rules.default_remodel(), %{
        name: Rules.default_name(owner_name || "Someone"),
        garden: %{}
      })

    plots =
      Rules.default_plots(Data.residence_property())
      |> Enum.map(&(&1 |> Map.delete(:plot_info_id) |> Map.put(:upkeep_expires_at, nil)))

    safe(fn -> Db.reset(residence_id, attrs, plots, opts) end) || {:error, :database}
  end

  # -- the zone the player is in ------------------------------------------------------

  @doc "Send a housing request to the zone the player is in (`Zone.HousingHooks.cast/3`)."
  @spec zone_request(map(), tuple()) :: :ok
  def zone_request(session, request) do
    with world_id when is_integer(world_id) <- session[:world_id],
         guid when is_integer(guid) <- session[:entity_guid] do
      GenServer.cast(
        BezgelorWorld.Zone.Instance.via_tuple(world_id, session[:instance_id] || 1),
        {:housing, guid, request}
      )
    end

    :ok
  end

  @doc "A request of a player who is still loading into a residence's zone instance (cast)."
  @spec arriving_request(non_neg_integer(), non_neg_integer() | nil, map(), tuple()) :: :ok
  def arriving_request(world_id, instance_id, character, request),
    do:
      GenServer.cast(
        BezgelorWorld.Zone.Instance.via_tuple(world_id, instance_id || 1),
        {:housing, {:arriving, character}, request}
      )

  # -- packets ------------------------------------------------------------------------

  @doc "A ServerHousingResult."
  def result_packet(residence_id, name, code),
    do: %P.ServerHousingResult{
      residence_id: residence_id || 0,
      player_name: name || "",
      result: code
    }

  @doc """
  The refusal of what takes a residence of one's own: Neighbour_PlayerNotAHomeowner (5) without
  a name, which the client's housing alerts show as "You are not a homeowner."
  """
  def not_a_homeowner, do: result_packet(0, "", 5)

  @doc false
  def encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    {module.opcode(), PacketWriter.to_binary(writer)}
  end

  defp safe(fun) do
    fun.()
  rescue
    error ->
      Logger.warning("[Housing] #{Exception.message(error)}")
      nil
  catch
    :exit, reason ->
      Logger.warning("[Housing] #{inspect(reason, limit: 5)}")
      nil
  end
end

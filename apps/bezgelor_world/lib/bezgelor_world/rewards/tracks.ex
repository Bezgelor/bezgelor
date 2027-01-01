defmodule BezgelorWorld.Rewards.Tracks do
  @moduledoc """
  The reward tracks of a player: what the client is told (`ServerRewardTracksReload` at world
  entry, `ServerRewardTrackUpdate` when something changes), choosing the active track
  (`ClientRewardTrackChooseTrack`) and claiming a reward point (`ClientRewardTrackClaimRewardPoint`).
  Rules and table reading are in `BezgelorWorld.Rewards.TrackRules`; storage in `BezgelorDb.RewardTracks`.

  Where the points come from:

    * **Loyalty (Cosmic Rewards)**: Cosmic Reward Points (account currency 8). A store
      purchase earns them (`BezgelorWorld.Storefront`), a game master can grant them
      (`/c account currency add loyalty 500`). The tiers are derived from the balance, so
      every way of changing the balance moves the tracks (`loyalty_changed/4` tells a
      connected client);
    * **Challenge tracks**: a completed challenge adds `points_per_tier/0` (100) per medal
      tier to the track the challenge names (`Challenge.reward_track`; designed, the tracks'
      costs of 300 to 1,200 make a reward every three bronze completions);
    * **Contract track PvE**: a PvE contract handed in adds the points of its quality
      (`Quest.Contracts.track_points/1`, `contract_completed/2`);
    * **Contract track PvP** has no point source: PvP contracts are not given out. A game master
      can give points (`/c rewardtrack points`). Both are sent at world entry, active, because
      the client's Contracts window needs them (`login_packet/1`).

  A claim checks, in this order: the row exists and is one the character is offered; its cost
  is reached; the choice exists; then it sets the claimed bit (one atomic statement) and
  grants the choice. A grant that fails (full bags) clears the bit again. Items go to the
  character's bags, account items to the account inventory (the player takes them), a row
  currency (credits) to the character.
  """

  alias BezgelorData.Store
  alias BezgelorDb.{AccountCurrencies, RewardTracks}
  alias BezgelorProtocol.Packets.World
  alias BezgelorWorld.Account.{Delivery, Items}
  alias BezgelorWorld.Inventory
  alias BezgelorWorld.Rewards.TrackRules
  alias BezgelorWorld.Spell.{Prerequisite, Unit}

  require Logger

  # AccountCurrencyType.Loyalty: Cosmic Reward Points
  @loyalty_currency 8
  @points_per_tier 100

  @type ctx :: %{required(:account_id) => integer(), required(:character_id) => integer() | nil, optional(any()) => any()}

  @doc "Challenge track points per medal tier (designed)."
  def points_per_tier, do: @points_per_tier

  @doc "The account currency the Loyalty tracks are derived from."
  def loyalty_currency, do: @loyalty_currency

  # -- what the client holds ---------------------------------------------------------------------

  @doc """
  ServerRewardTracksReload for a character entering the world: every Loyalty tier, the Challenge
  tracks, the Contract tracks and any track with progress.

  The Contract tracks (PvP 4, PvE 5, one of each type) are sent even without any points: the
  client's Contracts window draws its reward bar from
  `RewardTrackLib.GetActiveRewardTrackByType` and indexes the result without a nil check
  (`Contracts.lua` `DrawRewards`), so with no track of that type it stops with a Lua error at the
  contract board (production report 780). Each is the only track of its type, so it is always the
  active one (`active?/3`).
  """
  @spec login_packet(ctx()) :: struct()
  def login_packet(ctx) do
    # The stored rows, the points and the character are read once for the whole list: every
    # map entry sends it, with about 30 tracks.
    snap = snapshot(ctx)
    ctx = Map.put(ctx, :character, ctx[:character] || character_of(ctx) || %{})

    %World.ServerRewardTracksReload{tracks: Enum.map(shown_tracks(snap), &view(ctx, &1, snap))}
  end

  # ContractPvP 0, ContractPvE 1, Challenge 3 (RewardTrack.rewardTrackTypeEnum)
  @contract_pve 1
  @contract_types [0, @contract_pve]
  @challenge_type 3

  defp shown_tracks(%{rows: states}) do
    always = [TrackRules.loyalty_type(), @challenge_type | @contract_types]

    TrackRules.tracks()
    |> Map.values()
    |> Enum.filter(fn t -> t.type in always or Map.has_key?(states, t.id) end)
    |> Enum.sort_by(& &1.id)
  end

  # The per-request state: stored rows, Cosmic Reward Points.
  defp snapshot(ctx) do
    rows = RewardTracks.list(ctx.account_id, ctx.character_id)

    %{
      rows: Map.new(rows, &{&1.track_id, &1}),
      crp: AccountCurrencies.balance(ctx.account_id, @loyalty_currency)
    }
  end

  # A track as ServerRewardTrackAdd/Reload write it.
  defp view(ctx, track, snap) do
    row = Map.get(snap.rows, track.id)
    selected = TrackRules.select_rows(track, ctx.character_id, met?(ctx))

    %{
      track_id: track.id,
      points: points(track, row, snap),
      claimed: (row && row.claimed) || 0,
      unlocked: TrackRules.unlocked_mask(track.costs, points(track, row, snap)),
      reward_ids: Enum.map(selected, & &1.id),
      active: active?(track, row, snap)
    }
  end

  defp points(%{type: 2, id: id}, _row, snap), do: Map.get(TrackRules.loyalty_progress(snap.crp), id, 0)
  defp points(_track, row, _snap), do: (row && row.points) || 0

  defp active?(%{type: 2, id: id}, _row, snap), do: TrackRules.loyalty_active(snap.crp) == id
  # A Contract track is always the active one of its type: the tables have one of each, so
  # there is nothing to choose between.
  defp active?(%{type: type}, _row, _snap) when type in @contract_types, do: true
  defp active?(_track, row, _snap), do: (row && row.active) || false

  defp update_packet(view) do
    struct(World.ServerRewardTrackUpdate, Map.take(view, [:track_id, :points, :claimed, :unlocked, :active]))
  end

  # -- choosing --------------------------------------------------------------------------------------

  @doc "Make `track_id` the active track of its type (`ClientRewardTrackChooseTrack`)."
  @spec choose(ctx(), integer()) :: {[struct()], [atom()]}
  def choose(ctx, track_id) do
    snap = snapshot(ctx)

    case TrackRules.get(track_id) do
      nil ->
        Logger.warning("[RewardTrack] choose of unknown track #{track_id}", character_id: ctx.character_id)
        {[], []}

      %{type: 2} = track ->
        # Cosmic Rewards follow the points; there is nothing to choose, so restate the track.
        {[update_packet(view(ctx, track, snap))], []}

      track ->
        if prerequisite_met?(ctx, track.prerequisite_id) do
          others =
            TrackRules.tracks()
            |> Map.values()
            |> Enum.filter(&(&1.type == track.type and &1.id != track.id))
            |> Enum.filter(fn t -> match?(%{active: true}, Map.get(snap.rows, t.id)) end)

          for t <- others, do: RewardTracks.set_active(ctx.account_id, scope_character(ctx, t), t.id, false)
          RewardTracks.set_active(ctx.account_id, scope_character(ctx, track), track.id, true)

          snap = snapshot(ctx)
          Logger.info("[RewardTrack] track #{track.id} (#{track.name}) is now active", character_id: ctx.character_id)
          :telemetry.execute([:bezgelor, :reward, :track_chosen], %{count: 1}, %{track_id: track.id})
          Bezgelor.Events.emit(:reward_track_chosen, %{account_id: ctx.account_id, character_id: ctx.character_id, track_id: track.id})

          {for(t <- [track | others], do: update_packet(view(ctx, t, snap))), []}
        else
          Logger.warning("[RewardTrack] choose of track #{track.id} refused: prerequisite", character_id: ctx.character_id)
          {[update_packet(view(ctx, track, snap))], []}
        end
    end
  end

  # -- claiming --------------------------------------------------------------------------------------

  @doc "Claim reward row `rewards_id`, taking choice `choice` (`ClientRewardTrackClaimRewardPoint`)."
  @spec claim(ctx(), integer(), integer()) :: {[struct()], [atom()]}
  def claim(ctx, rewards_id, choice) do
    snap = snapshot(ctx)

    with {:ok, row, track} <- claimable_row(ctx, rewards_id),
         :ok <- cost_reached(track, row, snap),
         {:ok, pick} <- pick(row, choice),
         {:ok, _state} <- RewardTracks.claim(ctx.account_id, scope_character(ctx, track), track.id, row.index) |> claim_result(row) do
      case grant(ctx, row, pick) do
        {:ok, packets, effects} ->
          snap = snapshot(ctx)
          log_claim(ctx, track, row, pick)
          {[update_packet(view(ctx, track, snap)) | packets], effects}

        {:error, reason} ->
          RewardTracks.unclaim(ctx.account_id, scope_character(ctx, track), track.id, row.index)
          Logger.warning("[RewardTrack] claim of row #{rewards_id} failed: #{inspect(reason)}", character_id: ctx.character_id)
          {restate(ctx, track), []}
      end
    else
      {:error, reason, track} ->
        refused(ctx, rewards_id, reason)
        {restate(ctx, track), []}

      {:error, reason} ->
        refused(ctx, rewards_id, reason)
        {[], []}
    end
  end

  defp claim_result({:ok, state}, _row), do: {:ok, state}
  defp claim_result({:error, reason}, _row), do: {:error, reason}

  defp refused(ctx, rewards_id, reason) do
    Logger.warning("[RewardTrack] claim of row #{rewards_id} refused: #{inspect(reason)}",
      character_id: ctx.character_id,
      account_id: ctx.account_id
    )

    :telemetry.execute([:bezgelor, :reward, :claim_refused], %{count: 1}, %{reason: reason})
  end

  defp claimable_row(ctx, rewards_id) do
    with %{} = row <- TrackRules.row(rewards_id) || {:error, :unknown_reward},
         %{} = track <- TrackRules.get(row.track_id) || {:error, :unknown_track} do
      offered = TrackRules.select_rows(track, ctx.character_id, met?(ctx))

      cond do
        not Enum.any?(offered, &(&1.id == row.id)) -> {:error, :not_offered, track}
        true -> {:ok, row, track}
      end
    end
  end

  defp cost_reached(track, row, snap) do
    points = points(track, Map.get(snap.rows, track.id), snap)
    cost = Enum.at(track.costs, row.index, :infinity)

    if cost != :infinity and points >= cost, do: :ok, else: {:error, :not_enough_points, track}
  end

  # A row with choices needs a valid one; a row with only a currency takes choice 0.
  defp pick(%{choices: []} = row, 0), do: if(row.currency_amount > 0, do: {:ok, nil}, else: {:error, :no_reward})
  defp pick(%{choices: choices}, choice) when choice >= 0 and choice < length(choices), do: {:ok, Enum.at(choices, choice)}
  defp pick(_row, _choice), do: {:error, :bad_choice}

  defp restate(ctx, track), do: [update_packet(view(ctx, track, snapshot(ctx)))]

  # -- granting --------------------------------------------------------------------------------------

  defp grant(ctx, row, pick) do
    with {:ok, p1, e1} <- grant_choice(ctx, pick),
         {:ok, p2} <- grant_currency(ctx, row) do
      {:ok, p1 ++ p2, e1}
    end
  end

  defp grant_choice(_ctx, nil), do: {:ok, [], []}

  # Item2: into the character's bags.
  defp grant_choice(%{character_id: character_id}, %{type: 0, id: item_id, count: count}) when is_integer(character_id) do
    model = Inventory.load(character_id)

    with {:ok, model} <- Inventory.create(model, item_id, count, :reward),
         {:ok, packets} <- Inventory.commit(model, reason: :reward) do
      {:ok, packets, [:items_changed]}
    else
      {:error, reason} -> {:error, reason}
    end
  end

  # AccountItem: into the account inventory.
  defp grant_choice(ctx, %{type: 1, id: account_item_id, count: count}) do
    results = for _ <- 1..count, do: Items.grant(ctx.account_id, account_item_id)

    case Enum.find(results, &match?({:error, _}, &1)) do
      nil -> {:ok, Enum.flat_map(results, fn {:ok, packets} -> packets end), []}
      {:error, reason} -> {:error, reason}
    end
  end

  defp grant_choice(_ctx, other), do: {:error, {:unsupported_reward, other}}

  # CurrencyType 1 is credits; the others aren't used by any row.
  defp grant_currency(_ctx, %{currency_amount: 0}), do: {:ok, []}

  defp grant_currency(%{character_id: character_id}, %{currency_id: 1, currency_amount: amount}) when is_integer(character_id) do
    case BezgelorDb.Inventory.modify_currency(character_id, :gold, amount) do
      {:ok, currency} ->
        BezgelorWorld.EconomyEvents.currency(character_id, 1, amount, currency.gold, :reward)
        {:ok, [World.ServerCombatReward.currency(1, currency.gold)]}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp grant_currency(_ctx, row) do
    Logger.warning("[RewardTrack] currency type #{row.currency_id} in row #{row.id} is not granted")
    {:ok, []}
  end

  defp log_claim(ctx, track, row, pick) do
    Logger.info("[RewardTrack] claimed row #{row.id} of track #{track.id} (#{track.name})",
      character_id: ctx.character_id,
      account_id: ctx.account_id
    )

    :telemetry.execute([:bezgelor, :reward, :track_claimed], %{count: 1}, %{track_id: track.id, track_type: track.type})

    Bezgelor.Events.emit(:reward_track_claimed, %{
      account_id: ctx.account_id,
      character_id: ctx.character_id,
      track_id: track.id,
      track_type: track.type,
      rewards_id: row.id,
      cost_index: row.index,
      reward_type: pick && pick.type,
      reward_id: pick && pick.id,
      source: :reward
    })
  end

  # -- points ------------------------------------------------------------------------------------------

  @doc """
  The account's Cosmic Reward Points went from `old` to `new` (a purchase, a grant): the
  updates for the Loyalty tiers whose points or active state changed, for a connected client.
  """
  @spec loyalty_changed(integer(), integer(), integer(), map()) :: [struct()]
  def loyalty_changed(_account_id, old, new, ctx) when new <= old or not is_map(ctx), do: []

  def loyalty_changed(account_id, old, new, ctx) do
    ctx = Map.put_new(ctx, :account_id, account_id)
    before = TrackRules.loyalty_progress(old)
    now = TrackRules.loyalty_progress(new)
    was_active = TrackRules.loyalty_active(old)
    is_active = TrackRules.loyalty_active(new)
    snap = snapshot(ctx) |> Map.put(:crp, new)

    Bezgelor.Events.emit(:reward_track_points, %{
      account_id: account_id,
      character_id: ctx[:character_id],
      track_type: TrackRules.loyalty_type(),
      amount: new - old,
      balance: new,
      source: :store
    })

    for track <- TrackRules.tracks() |> Map.values() |> Enum.filter(&(&1.type == TrackRules.loyalty_type())) |> Enum.sort_by(& &1.id),
        Map.get(before, track.id) != Map.get(now, track.id) or (was_active == track.id) != (is_active == track.id) do
      update_packet(view(ctx, track, snap))
    end
  end

  @doc """
  Points on a non-Loyalty track for a character (a completed challenge, a GM grant). Returns
  the update packet; with `push: true` it is also sent to the character's connection.
  """
  @spec add_points(ctx(), integer(), pos_integer(), atom(), keyword()) :: {:ok, [struct()]} | {:error, :unknown_track | :loyalty_track}
  def add_points(ctx, track_id, points, source, opts \\ []) do
    case TrackRules.get(track_id) do
      nil ->
        {:error, :unknown_track}

      %{type: 2} ->
        {:error, :loyalty_track}

      track ->
        state = RewardTracks.add_points(ctx.account_id, scope_character(ctx, track), track.id, points)

        Logger.info("[RewardTrack] +#{points} points on track #{track.id} (#{track.name}), now #{state.points} (#{source})",
          character_id: ctx.character_id,
          account_id: ctx.account_id
        )

        :telemetry.execute([:bezgelor, :reward, :track_points], %{points: points}, %{track_id: track.id, source: source})

        Bezgelor.Events.emit(:reward_track_points, %{
          account_id: ctx.account_id,
          character_id: ctx.character_id,
          track_type: track.type,
          track_id: track.id,
          amount: points,
          balance: state.points,
          source: source
        })

        packets = restate(ctx, track)
        if opts[:push], do: Delivery.push_to_character(ctx.character_id, packets)
        {:ok, packets}
    end
  end

  @doc """
  A challenge was completed with `tiers` medal tiers (1 to 3): points on its reward track.
  Called from the zone's challenge reward; runs off the zone process.
  """
  @spec challenge_completed(integer() | nil, integer() | nil, integer() | nil, integer()) :: :ok
  def challenge_completed(character_id, track_id, _challenge_id, tiers)
      when is_integer(character_id) and is_integer(track_id) and track_id > 0 and tiers > 0 do
    Task.start(fn ->
      with %{account_id: account_id} <- BezgelorDb.Characters.get_character(character_id),
           ctx = %{account_id: account_id, character_id: character_id} do
        add_points(ctx, track_id, tiers * @points_per_tier, :challenge, push: true)
      end
    end)

    :ok
  end

  def challenge_completed(_character_id, _track_id, _challenge_id, _tiers), do: :ok

  @doc """
  A PvE contract worth `points` was handed in: points on the PvE contract track, the only one of its type. Returns the
  packets for the player, and sends nothing itself: it runs in the hand-in's transaction, which may still be undone.
  """
  @spec contract_completed(ctx(), pos_integer()) :: [struct()]
  def contract_completed(ctx, points) do
    with %{id: track_id} <-
           Enum.find(Map.values(TrackRules.tracks()), &(&1.type == @contract_pve)),
         {:ok, packets} <- add_points(ctx, track_id, points, :contract) do
      packets
    else
      _ -> []
    end
  end

  # -- helpers -----------------------------------------------------------------------------------------

  defp scope_character(ctx, track), do: if(TrackRules.scope(track) == :account, do: nil, else: ctx.character_id)

  defp prerequisite_met?(_ctx, id) when id in [0, nil], do: true
  defp prerequisite_met?(ctx, id), do: met?(ctx).(id)

  # Prerequisites the server can judge are enforced; others are trusted (as account items do).
  defp met?(ctx) do
    unit = unit(ctx)

    fn id ->
      if Items.evaluable?(id), do: Prerequisite.met?(id, unit), else: true
    end
  end

  defp unit(ctx) do
    character = ctx[:character] || character_of(ctx) || %{}

    Unit.player_facts(character, %{abilities: []})
  end

  defp character_of(%{account_id: account_id, character_id: character_id}) when is_integer(character_id),
    do: BezgelorDb.Characters.get_character(account_id, character_id)

  defp character_of(_), do: nil

  @doc false
  def known_track?(id), do: Store.get_reward_track(id) != :error
end

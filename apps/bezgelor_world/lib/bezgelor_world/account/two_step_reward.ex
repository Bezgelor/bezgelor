defmodule BezgelorWorld.Account.TwoStepReward do
  @moduledoc """
  The 2-Step Verification reward (GitHub #119).

  Retail gave accounts with 2-Step Verification the entitlement `TwoStepVerification`
  (Entitlement.tbl id 9, a character-scope entitlement of at most 1) and, through it,
  the buff spell 70391 ("2-Factor Auth Reward - XP, Prestige, Renown Bonus", +5% to the
  XP, Prestige and Renown gain) and the title 294. The entitlement row names both
  (`spell4IdPersistentBuff`, `characterTitleId`).

  On every world entry `sync/1` mirrors the account's 2FA state (`BezgelorDb.TwoFactor`)
  into the character:

    * **on**: the entitlement is set to 1 and the title is granted (restored if it was
      revoked);
    * **off**: the entitlement goes to 0, the title is revoked (and cleared if it was the
      active one).

  Both are idempotent, so a repeated world entry changes nothing. The buff is applied by
  the zone from the entitlement (`BezgelorWorld.Zone.EntitlementHooks`): while the count is
  above 0, the entitlement's persistent buff is on the player.

  Turning 2FA on or off while a character of the account is playing (`BezgelorDb.TwoFactor`
  emits `login.2fa_enabled`, `login.2fa_disabled` or `login.2fa_reset`) does the same at once
  (`follow/1`): the title through the character's progress tracker, which would otherwise write
  its old list back, the count with its packets, and the buff in the zone.
  """

  alias BezgelorData.Store
  alias BezgelorDb.{Accounts, Titles, TwoFactor}
  alias BezgelorDb.Entitlements, as: Db
  alias BezgelorWorld.Account.Entitlements
  alias BezgelorWorld.Progress.Titles, as: Rules
  alias BezgelorWorld.{Progress, Social, WorldManager}
  alias BezgelorWorld.Zone.Instance

  require Logger

  @handler "bezgelor-two-step-reward"
  @events [
    [:bezgelor, :login, :"2fa_enabled"],
    [:bezgelor, :login, :"2fa_disabled"],
    [:bezgelor, :login, :"2fa_reset"]
  ]

  # Entitlement.tbl: TwoStepVerification
  @entitlement 9

  @doc "The entitlement id."
  def entitlement, do: @entitlement

  @doc "Attach the handler that follows a change of 2FA (world application start). Idempotent."
  @spec attach() :: :ok
  def attach do
    :telemetry.detach(@handler)
    :ok = :telemetry.attach_many(@handler, @events, &__MODULE__.handle_event/4, nil)
  end

  @doc false
  # Telemetry detaches a handler that raises, and nothing attaches it again.
  def handle_event(_event, _measurements, %{account_id: account_id}, _config) do
    # The character may be on another world instance of the cluster; nobody waits for that one.
    if Node.list() != [], do: :erpc.multicast(Node.list(), __MODULE__, :follow, [account_id])
    follow(account_id)
  catch
    kind, reason ->
      Logger.error("[TwoStep] reward not updated in play: " <> Exception.format(kind, reason, __STACKTRACE__),
        account_id: account_id
      )
  end

  def handle_event(_event, _measurements, _meta, _config), do: :ok

  @doc """
  The account's 2FA was turned on or off: bring the character it is playing on this node in line
  now. An account that is not playing gets it at the next world entry (`sync/1`).
  """
  @spec follow(integer()) :: :granted | :revoked | :unchanged | :offline
  def follow(account_id) do
    case WorldManager.get_session(account_id) do
      %{character_id: character_id} = session when is_integer(character_id) ->
        follow(session, account_id, enabled?(account_id))

      _ ->
        :offline
    end
  end

  defp follow(%{character_id: character_id} = session, account_id, enabled?) do
    ctx = %{account_id: account_id, character_id: character_id}
    wanted = if enabled?, do: 1, else: 0

    if Entitlements.stored(ctx, @entitlement, :character) == wanted do
      :unchanged
    else
      {:ok, _count, packets} = Entitlements.set(ctx, @entitlement, wanted)
      if is_pid(session.connection_pid), do: Enum.each(packets, &Social.send_to_connection(session.connection_pid, &1))

      with {:ok, %{characterTitleId: title_id}} when title_id > 0 <- Store.get_entitlement(@entitlement),
           do: Progress.command(character_id, {if(enabled?, do: :grant_title, else: :revoke_title), title_id})

      with %{zone_id: zone_id, entity_guid: guid} when is_integer(zone_id) and is_integer(guid) <- session,
           do: Instance.entitlements_changed({zone_id, session.instance_id || 1}, guid)

      result = if enabled?, do: :granted, else: :revoked
      log(result, character_id, account_id)
      result
    end
  end

  @doc "Does this account have 2-Step Verification turned on?"
  @spec enabled?(integer()) :: boolean()
  def enabled?(account_id) do
    case Accounts.get_by_id(account_id) do
      %{} = account -> TwoFactor.enabled?(account)
      _ -> false
    end
  end

  @doc """
  Bring the character's entitlement and title in line with its account's 2FA state.
  Returns `:granted | :revoked | :unchanged`.
  """
  @spec sync(map()) :: :granted | :revoked | :unchanged
  def sync(%{id: character_id, account_id: account_id}) when is_integer(character_id) and is_integer(account_id) do
    sync(character_id, account_id, enabled?(account_id))
  end

  def sync(_character), do: :unchanged

  @doc false
  def sync(character_id, account_id, enabled?) do
    wanted = if enabled?, do: 1, else: 0
    current = Map.get(Db.list_character(character_id), @entitlement, 0)

    title_changed? = sync_title(character_id, enabled?)

    cond do
      current != wanted ->
        Db.set_character(character_id, @entitlement, wanted)
        result = if enabled?, do: :granted, else: :revoked
        log(result, character_id, account_id)
        result

      title_changed? ->
        :unchanged

      true ->
        :unchanged
    end
  end

  # The title the entitlement names; true when a row changed.
  defp sync_title(character_id, enabled?) do
    with {:ok, %{characterTitleId: title_id}} when title_id > 0 <- Store.get_entitlement(@entitlement) do
      state = Rules.new(Titles.list(character_id), Titles.active(character_id))

      if enabled? do
        case Rules.add(state, title_id) do
          {new, {change, _}} when change in [:added, :restored] -> save(character_id, new, title_id)
          _ -> false
        end
      else
        case Rules.revoke(state, title_id) do
          {new, changes} when is_list(changes) -> save(character_id, new, title_id)
          _ -> false
        end
      end
    else
      _ -> false
    end
  end

  defp save(character_id, state, title_id) do
    Titles.save_all(character_id, Rules.rows(state))
    if state.active != Titles.active(character_id), do: Titles.set_active(character_id, state.active)
    Logger.debug("[TwoStep] title #{title_id} synced", character_id: character_id)
    true
  end

  defp log(result, character_id, account_id) do
    Logger.info("[TwoStep] entitlement #{@entitlement} #{result} from the account's 2-Step Verification state",
      character_id: character_id,
      account_id: account_id
    )

    :telemetry.execute([:bezgelor, :account, :two_step_reward], %{count: 1}, %{result: result})

    Bezgelor.Events.emit(:reward_two_step, %{
      account_id: account_id,
      character_id: character_id,
      result: result,
      entitlement_id: @entitlement
    })
  end
end

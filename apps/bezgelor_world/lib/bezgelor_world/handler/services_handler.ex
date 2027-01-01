defmodule BezgelorWorld.Handler.RepairHandler do
  @moduledoc """
  ClientRepairItems (0x014C): repair one item or everything at the vendor the
  player has open (`BezgelorWorld.Repair`). The vendor must still be within
  reach (`BezgelorWorld.Interaction`); otherwise ServerGenericError
  `VendorTooFar`. A repair with a guild id in the message is paid from that
  guild's credits (`BezgelorWorld.Guild.Bank.pay_repair/3`): the member's rank
  needs a repair limit (copper a day) and the bank the credits; the payment and
  the repair are one transaction. A refusal is a `ServerGuildResult`.

  Logs `[Repair]` and emits `[:bezgelor, :repair, :done]` telemetry with the
  credits paid and the number of items.
  """
  @behaviour BezgelorProtocol.Handler

  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.{ClientRepairItems, ServerGenericError}
  alias BezgelorWorld.Handler.InventoryHandler
  alias BezgelorWorld.{Interaction, Repair, Vendor}

  require Logger

  @impl true
  def handle(payload, state) do
    case ClientRepairItems.read(PacketReader.new(payload)) do
      {:ok, %ClientRepairItems{guild_id: guild_id} = request, _} when guild_id != 0 ->
        guild_repair(request, state)

      {:ok, request, _} ->
        repair(request, state)

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp repair(request, state) do
    session = state.session_data
    unit = Vendor.selected_unit()

    if unit && Interaction.near?(session, unit) do
      InventoryHandler.run(state, "ClientRepairItems", fn model, money ->
        result = Repair.repair(model, money, request.item_guid)
        report(result, session, request, model)
        result
      end)
    else
      Logger.warning(
        "[Repair] #{session[:character_name]} asked for a repair without a vendor in reach " <>
          "(unit #{inspect(unit)})"
      )

      InventoryHandler.reply(
        [%ServerGenericError{error: ServerGenericError.vendor_too_far()}],
        state
      )
    end
  end

  # Repair paid by a guild: price the repair as if the player had the credits,
  # check the guild would pay, then repair with the payment as one transaction.
  defp guild_repair(request, state) do
    session = state.session_data
    unit = Vendor.selected_unit()
    gid = request.guild_id
    ctx = %{character_id: session[:character_id], character_name: session[:character_name]}

    cond do
      not (unit && Interaction.near?(session, unit)) ->
        InventoryHandler.reply(
          [%ServerGenericError{error: ServerGenericError.vendor_too_far()}],
          state
        )

      true ->
        InventoryHandler.run(state, "ClientRepairItems", fn model, _money ->
          case Repair.repair(model, %{1 => 1_000_000_000_000}, request.item_guid) do
            {:ok, repaired, deltas, packets} ->
              price = deltas |> Enum.map(fn {_currency, delta} -> -delta end) |> Enum.sum()

              case BezgelorWorld.Guild.Bank.check_repair(ctx, gid, price) do
                :ok ->
                  report({:ok, repaired, [{1, -price}], packets}, session, request, model)
                  {:ok, repaired, [{:guild, ctx, gid, price}], packets}

                {:error, reason} ->
                  Logger.warning("[Repair] #{ctx.character_name}: guild #{gid} won't pay #{price}: #{reason}")

                  {:error,
                   %BezgelorProtocol.Packets.World.Guild.Messages.Result{
                     id: gid,
                     result: BezgelorWorld.Guild.Result.code(reason)
                   }}
              end

            other ->
              other
          end
        end)
    end
  end

  defp report({:ok, _model, deltas, _packets}, session, request, model) do
    paid = deltas |> Enum.map(fn {_currency, delta} -> -delta end) |> Enum.sum()
    items = length(Repair.repairable(model))

    Logger.info(
      "[Repair] #{session[:character_name]} repaired " <>
        "#{if request.item_guid == 0, do: "#{items} item(s)", else: "item #{request.item_guid}"} " <>
        "for #{paid} copper (the client sent #{request.price})"
    )

    Bezgelor.Events.emit(:repair_done, %{
      character_id: session[:character_id],
      amount: paid,
      items: if(request.item_guid == 0, do: items, else: 1)
    })
  end

  defp report({:error, _}, session, request, _model),
    do:
      Logger.warning(
        "[Repair] #{session[:character_name]} can't afford the repair (#{inspect(request)})"
      )

  defp report({:ignore, reason}, session, _request, _model),
    do: Logger.info("[Repair] #{session[:character_name]}: nothing repaired (#{inspect(reason)})")
end

defmodule BezgelorWorld.Handler.BindHandler do
  @moduledoc """
  ClientCastBindPointSpell (0x0098): the player right-clicked a Transmat Terminal.
  The client sends it before it asks anything, so nothing is bound yet: a press
  that may bind (`BezgelorWorld.Recall.bindable/2`) has the zone cast the bind spell,
  which opens the client's Yes/No window (`BezgelorWorld.Zone.BindPrompt`).

  On Yes the zone runs `confirmed/2` in the player's connection. It checks the
  terminal again and binds (`BezgelorWorld.Recall.bind/3`). No, closing the window or
  leaving it open binds nothing. On success (`success_packets/1`):

    * ServerBindPoint, which makes `GameLib.HasBindPoint()` true. Its handler
      (`0x1403cbb10`) stores the id and fires only a tutorial trigger; nothing
      the player sees;
    * ServerSpellUpdate of the Recall - Transmat spell (already in the spell book,
      `BezgelorProtocol.AbilityPackets.system_abilities/0`): its handler fires
      `AbilityBookChange`, the event the Recall button (`RecallFrame.lua`)
      refreshes on, so the button shows the recall at once;
    * ServerRealmBroadcast, tier Medium: "Recall point set: <terminal>." in large
      text over the player (`FloatText:OnRealmBroadcastTierMedium`) and in the
      Realm chat channel (the handler `0x1403ec722` adds the line). Designed: the
      client has no bind message of its own, and a System chat line alone went
      unnoticed in the client test (bug report 4).

  A successful bind also counts as a use of the terminal for quests
  (`BezgelorWorld.Zone.Instance.credit_activation/3`): an objective whose units
  include the terminal advances, as an activation would advance it.

  A refusal (too far, wrong faction, not a terminal), at the press or after the
  Yes, is a System chat line and changes nothing.
  """
  @behaviour BezgelorProtocol.Handler

  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.AbilityPackets

  alias BezgelorProtocol.Packets.World.{
    ClientCastBindPointSpell,
    ServerBindPoint,
    ServerRealmBroadcast,
    ServerSpellUpdate
  }

  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Durability.Service
  alias BezgelorWorld.Handler.InventoryHandler
  alias BezgelorWorld.{BindPoint, Recall}
  alias BezgelorWorld.Zone.Instance, as: ZoneInstance

  require Logger

  @impl true
  def handle(payload, state) do
    case ClientCastBindPointSpell.read(PacketReader.new(payload)) do
      {:ok, request, _} -> ask(request, state)
      {:error, reason} -> {:error, reason}
    end
  end

  defp ask(request, state) do
    session = state.session_data

    with character_id when not is_nil(character_id) <- session[:character_id],
         {:ok, _bind_point} <- Recall.bindable(session, request.unit_id) do
      in_zone(session, &ZoneInstance.ask_bind(&1, &2, request.unit_id, request.cast_id))
      {:ok, state}
    else
      nil -> {:ok, state}
      {:error, reason} -> InventoryHandler.reply(refused(session, request.unit_id, reason), state)
    end
  end

  @doc """
  The player answered Yes for the terminal `unit_id`: bind. Runs in the player's
  connection (its `{:run, ...}` message); returns `{result, packets, state}`.
  """
  @spec confirmed(map(), non_neg_integer()) ::
          {:ok | {:error, atom()}, [{atom(), binary()}], map()}
  def confirmed(state, unit_id) do
    session = state.session_data

    with character_id when not is_nil(character_id) <- session[:character_id],
         {:ok, bind_point} <- Recall.bind(session, character_id, unit_id) do
      Logger.info(
        "[Recall] #{session[:character_name]} bound to #{bind_point.name} " <>
          "(bind point #{bind_point.id}, world #{bind_point.world_id})"
      )

      :telemetry.execute([:bezgelor, :recall, :bound], %{count: 1}, %{
        character_id: character_id,
        bind_point_id: bind_point.id
      })

      state = update_character(state, bind_point.id)
      # The bind is the terminal's use: a quest objective that asks for it ("Bind at the Transmat
      # Terminal", quest 9875's objective 18910: ActivateEntity, TargetGroup 8393 = the Bloodfire
      # Village terminal 10817) counts it as an activation. The client sends no activation for a
      # terminal, only this message. The zone also learns the new bind point: a step still waiting on
      # the ones before it counts once they are done (`PlayerQuests.bound/2`).
      in_zone(session, &ZoneInstance.bound(&1, &2, unit_id, bind_point.id))

      {:ok, Service.encode(success_packets(bind_point.id)), state}
    else
      nil ->
        {{:error, :no_character}, [], state}

      {:error, reason} ->
        {{:error, reason}, Service.encode(refused(session, unit_id, reason)), state}
    end
  end

  defp refused(session, unit_id, reason) do
    Logger.warning(
      "[Recall] #{session[:character_name]} could not bind to unit #{unit_id}: #{reason}"
    )

    [ServerChat.system(refusal(reason))]
  end

  @doc "The packets that answer a successful bind to `bind_point_id`."
  @spec success_packets(pos_integer()) :: [struct()]
  def success_packets(bind_point_id) do
    [%ServerBindPoint{bind_point_id: bind_point_id}] ++
      recall_refresh_packets() ++
      [ServerRealmBroadcast.new(:medium, "Recall point set: #{BindPoint.name(bind_point_id)}.")]
  end

  @doc """
  ServerSpellUpdate of the Recall - Transmat spell: fires the client's
  `AbilityBookChange`, on which the Recall button redraws.
  """
  @spec recall_refresh_packets() :: [struct()]
  def recall_refresh_packets do
    case AbilityPackets.recall_bind_base() do
      nil -> []
      base -> [%ServerSpellUpdate{spell4_base_id: base, tier_index: 1, activated: true}]
    end
  end

  # Call `fun` with the zone's key and the player's guid, for a player in the world.
  defp in_zone(session, fun) do
    with world_id when not is_nil(world_id) <- session[:world_id],
         guid when not is_nil(guid) <- session[:entity_guid] do
      fun.({world_id, session[:instance_id] || 1}, guid)
    end
  end

  defp update_character(state, bind_point_id) do
    case state.session_data[:character] do
      %{} = character ->
        put_in(state.session_data[:character], Map.put(character, :bind_point_id, bind_point_id))

      _ ->
        state
    end
  end

  defp refusal(:too_far), do: "You are too far from the Transmat Terminal."
  defp refusal(:wrong_faction), do: "You can't bind to that Transmat Terminal."
  defp refusal(_), do: "You can't bind your recall point there."
end

defmodule BezgelorWorld.Handler.StuckHandler do
  @moduledoc """
  ClientStuck (0x0831): the Recall button and the /stuck window
  (`BezgelorWorld.Recall.start/3`). `RecallBind`, `RecallHouse` and the
  unstuck (`RecallDeath`) start their cast in the zone. A recall that can't start (no bind point, no
  residence) is a System chat line.

  The window's third choice, `RecallDeath` (the "free suicide" unstuck), casts the client's own
  spell: Spell4 52577, or 53455 while that is on cooldown. Its SupportStuck effect kills the caster,
  who wakes at a Holo-Crypt; the fight rules are `/c stuck`'s (`BezgelorWorld.Zone.UnstuckHooks`).
  """
  @behaviour BezgelorProtocol.Handler

  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ClientStuck
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Handler.InventoryHandler
  alias BezgelorWorld.Recall

  require Logger

  @impl true
  def handle(payload, state) do
    case ClientStuck.read(PacketReader.new(payload)) do
      {:ok, %ClientStuck{action: action, cast_id: cast_id}, _} -> stuck(action, cast_id, state)
      {:error, reason} -> {:error, reason}
    end
  end

  defp stuck(action, cast_id, state) do
    case action do
      1 -> recall(:recall_bind, cast_id, state)
      2 -> recall(:recall_house, cast_id, state)
      3 -> recall(:recall_death, cast_id, state)
      other -> unsupported(other, state)
    end
  end

  defp recall(kind, cast_id, state) do
    session = state.session_data

    case Recall.start(session, kind, cast_id) do
      :ok ->
        Logger.info("[Recall] #{session[:character_name]} started #{kind} (cast #{cast_id})")
        {:ok, state}

      {:error, reason} ->
        Logger.warning("[Recall] #{session[:character_name]} #{kind} refused: #{reason}")
        InventoryHandler.reply([ServerChat.system(refusal(reason))], state)
    end
  end

  defp unsupported(action, state) do
    Logger.warning(
      "[Recall] #{state.session_data[:character_name]}: ClientStuck action #{action} isn't supported"
    )

    {:ok, state}
  end

  defp refusal(:no_bind_point), do: "You haven't bound your recall point yet."
  defp refusal(:unknown_bind_point), do: "Your bind point can't be found."
  defp refusal(:no_residence), do: "You don't have a residence to recall to."
  defp refusal(_), do: "You can't recall right now."
end

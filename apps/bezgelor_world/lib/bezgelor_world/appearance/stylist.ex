defmodule BezgelorWorld.Appearance.Stylist do
  @moduledoc """
  A new look saved at a stylist (ClientCharacterAppearanceChange, 0x0144). Port of
  NexusForever `ClientAppearanceChangeHandler` and `CustomisationManager`.

  The client opens its CharacterCustomization window at a stylist (Creature2 activation
  0x1000, see `BezgelorWorld.Vendor.offered?/1`) and sends the whole look when the player
  commits it: race, sex, the customization labels and values of its race and sex, every bone
  slider, and whether to pay in service tokens.

  **Checked as NexusForever does** (refused with nothing changed, and logged):

    * the race has a race row (CharacterCustomization flag Race) for the character's faction;
    * every changed label and value has a price row (CharacterCustomizationSelection, row 1
      left out as the client leaves it out), and a label of a faction
      (CharacterCustomizationLabel) belongs to the character's faction. A value the creation
      screen offers with no price row is sold at 0, as the client's stylist screen prices it
      (an unlisted value shows 0; checked in game). The client tables have one: the Dominion
      Chua man's body type (label 25) 100, the body type other races have at 80;
    * the player can pay.

  **Checked as well** (designed; `docs/design/designed-values.md`):

    * the player is at a stylist: the last unit it interacted with is a stylist
      (`BezgelorWorld.Handler.NpcHandler` records it) in its zone and within reach
      (`BezgelorWorld.Interaction`, GameFormula 237); NexusForever has this as a to-do;
    * the counts match and stay within the creation screen's limits, and bone values are
      within its range;
    * a changed value is one the race, sex and faction can pick, the creation screen's list
      (`BezgelorProtocol.Customization.pickable/3`); with a new race or sex, every value is;
    * a new race or sex is a body character creation offers the faction, with the character's
      class (an enabled CharacterCreation row), and is paid in service tokens;
    * with the same race and sex, no label the character has goes missing, of those its index
      has (a stored label the index does not have, as v1.2.6's starter characters have, is one
      the client never sends);
    * something changed.

  **Left out:** a label the body's index does not have, unless it is the other faction's
  (refused above). The client never sends one (`BezgelorProtocol.Customization`, "Only the
  index's labels are stored"), so the save stores the look without it and logs it.

  **Not checked, as the client does not:** that the look has every body part. The client's
  window offers every value of its index and draws a look from the same rows the server
  does (`BezgelorProtocol.Customization`), so a look with no row for a part (an Aurin man's
  face 9 has no eyes, a Draken man's face 7 with eye color 7 none either) is what its
  preview showed the player, and is saved as such.

  **Price** (NexusForever `CalculateCostCredits` / `CalculateCostTokens`):

    * in credits: the price of every label and value that changed, plus GameFormula 1175
      (dataint0) when the bones changed and no face label (1, 21 or 22, the client's own
      list) did;
    * in service tokens: the price row of the new race's race row when the race or sex
      changed, else GameFormula 1176 (dataint0, 10 when absent). Service tokens are free in
      the storefront's free mode (`BezgelorWorld.Storefront.Mode`), as for costumes.

  **Saved**: race, sex, labels, values, bones and the body visuals worked out from them
  (`BezgelorProtocol.Customization.visuals/5`), and the payment, in one transaction: a save
  that fails or raises takes nothing (the balance is as it was). Then:

    * everyone in the zone, the player included, is sent the new visuals
      (ServerEntityVisualUpdate, which carries race and sex) and bones (ServerEntityBoneUpdate),
      and the zone's player info takes the new look (`BezgelorWorld.EquipmentRefresh.appearance_changed/3`);
    * the connection's copy of the character takes it, so the next zone shows it
      (`BezgelorWorld.Appearance.Session`);
    * the who and friends lists take the new race and sex (`BezgelorWorld.Social.Presence`),
      and the group's record within a second (`BezgelorWorld.Group.ZoneHooks.report/1`).

  After a race or sex change (designed): the player is told in the middle of the screen
  (ServerRealmBroadcast, tier Medium: a centre-screen notice and a chat line) and, after
  `relog_ms/0` (5 seconds), goes back to character select, as with a logout
  (`BezgelorWorld.Appearance.Session`). The client's TargetFrame builds the player's own
  unit-frame portrait only when the interface loads, so without this it would keep the old
  body until `/reloadui` or a relog.

  No ServerCharacterAppearanceResult is sent, as NexusForever sends none: the client's
  CharacterCustomization window does not listen for its event (CharacterRecustomizationResult).
  """

  alias BezgelorData.Store
  alias BezgelorDb.{Characters, Inventory, Repo, WriteBehind}
  alias BezgelorProtocol.Customization
  alias BezgelorProtocol.Packets.World.{ServerCombatReward, ServerRealmBroadcast}
  alias BezgelorWorld.Account.Currencies
  alias BezgelorWorld.Handler.InventoryHandler

  require Logger

  # AccountCurrencyType.ServiceToken
  @service_token 9
  # The face labels: a change to one of them includes the bones (NexusForever, the client's
  # hard-coded list).
  @face_labels [1, 21, 22]
  # The creation screen's limits (CharacterCreateHandler; ServerEntityCreate writes the bone
  # count in 6 bits).
  @max_pairs BezgelorProtocol.Packets.World.ServerCharacterList.max_look_pairs()
  @max_bones 63
  @min_bone -10.0
  @max_bone 10.0
  # After a race or sex change the player goes back to character select, so the client builds
  # the interface again with the new body (designed; the unit-frame portrait is otherwise drawn
  # only when the interface loads). The notice says why; the wait lets the player see the new look.
  @relog_notice "Your new look is saved. Returning to character select to update your character..."
  @relog_ms 5_000

  @doc """
  Save the look in `request` (a parsed ClientCharacterAppearanceChange) for the character in
  `ctx`. Returns `{packets, effects}` for `BezgelorWorld.Appearance.Session.run/5`.
  """
  @spec change(map(), map()) :: {[struct()], [tuple()]}
  def change(ctx, request) do
    character = ctx.character

    result =
      try do
        do_change(ctx, request)
      rescue
        # The transaction has rolled back: nothing was paid or stored.
        error ->
          Logger.error(
            "[Stylist] look change failed, nothing paid or saved: #{Exception.message(error)}",
            character_id: character.id
          )

          {:error, :raised}
      end

    case result do
      {:ok, updated, charged} ->
        economy(character, charged)

        Logger.info(
          "[Stylist] look changed (race #{updated.race}, sex #{updated.sex}, paid #{inspect(charged_amount(charged))})",
          character_id: character.id
        )

        if updated.race != character.race or updated.sex != character.sex do
          {charged_packets(charged) ++ [ServerRealmBroadcast.new(:medium, @relog_notice)],
           [{:appearance_changed, updated}, {:return_to_character_select, relog_ms()}]}
        else
          {charged_packets(charged), [{:appearance_changed, updated}]}
        end

      {:error, reason} ->
        Logger.warning("[Stylist] look change refused: #{inspect(reason)}",
          character_id: character.id
        )

        {if(reason == :timeout, do: [InventoryHandler.still_saving()], else: []), []}
    end
  end

  @doc """
  What the look in `request` costs `character`: `{:ok, {:credits, n}}`,
  `{:ok, {:tokens, n}}` or `{:error, reason}` when it can't be saved.
  """
  @spec price(map(), map()) :: {:ok, {:credits | :tokens, non_neg_integer()}} | {:error, atom()}
  def price(character, request) do
    index = index(character, request)
    {request, _left_out} = index_labels(character, request, index)
    price(character, request, index)
  end

  # The requested body's index (`Customization.index/3`), built once for the request.
  defp index(character, request),
    do: Customization.index(request.race, request.sex, character.faction_id)

  # The request without the labels its body's index does not have, and those labels
  # (`Customization.index_labels/3`; the client sends none). A label of the other faction stays,
  # to be refused (`check_pairs/5`), and so does every label of a request out of shape (counts
  # that differ, too many pairs, a label twice), to be refused (`check_shape/1`).
  defp index_labels(character, %{labels: labels, values: values} = request, index)
       when length(labels) == length(values) and length(labels) <= @max_pairs do
    if length(Enum.uniq(labels)) == length(labels),
      do: leave_out(character, request, index),
      else: {request, []}
  end

  defp index_labels(_character, request, _index), do: {request, []}

  defp leave_out(character, %{labels: labels, values: values} = request, index) do
    faction = character.faction_id
    {_kept, _values, outside} = Customization.index_labels(index, labels, values)

    case Enum.filter(outside, &(Store.customization_label_faction(&1) in [0, faction])) do
      [] ->
        {request, []}

      left_out ->
        pairs = for {l, _} = pair <- Enum.zip(labels, values), l not in left_out, do: pair
        {kept_labels, kept_values} = Enum.unzip(pairs)
        {%{request | labels: kept_labels, values: kept_values}, left_out}
    end
  end

  defp price(character, request, index) do
    with :ok <- check_shape(request),
         :ok <- check_race(character, request, index),
         pairs = Enum.zip(request.labels, request.values),
         changed = changed_pairs(character, pairs),
         :ok <- check_pairs(character, request, pairs, changed, index),
         :ok <- check_no_dropped_labels(character, request, index),
         :ok <- check_something_changed(character, request, changed) do
      if request.use_service_tokens,
        do: {:ok, {:tokens, token_cost(character, request)}},
        else: {:ok, {:credits, credit_cost(character, request, changed)}}
    end
  end

  @doc """
  Whether the session's player is at a stylist: the stylist unit it last interacted with
  (`session_data[:stylist_unit]`) is in its zone and within reach.
  """
  @spec at_stylist?(map()) :: boolean()
  def at_stylist?(session) do
    case session[:stylist_unit] do
      unit_id when is_integer(unit_id) -> BezgelorWorld.Interaction.near?(session, unit_id)
      _ -> false
    end
  end

  defp do_change(ctx, request) do
    character = ctx.character
    save = Map.get(ctx, :save, &Characters.change_appearance/2)

    with :ok <- check_at_stylist(ctx) do
      # The payment and the saved look are one transaction: a refused save, or a raise, leaves
      # the balance as it was. The economy event is sent after the commit (`change/2`).
      WriteBehind.transaction(character.id, fn ->
        index = index(character, request)
        {request, left_out} = index_labels(character, request, index)

        if left_out != [] do
          Logger.info("[Stylist] labels outside the index left out: #{inspect(left_out)}",
            character_id: character.id
          )
        end

        with {:ok, cost} <- price(character, request, index),
             {:ok, charged} <- charge(ctx, cost),
             {:ok, updated} <- store(save, character, request, index) do
          {updated, charged}
        else
          {:error, reason} -> Repo.rollback(reason)
        end
      end)
      |> case do
        {:ok, {updated, charged}} -> {:ok, updated, charged}
        {:error, reason} -> {:error, reason}
      end
    end
  end

  defp store(save, character, request, index) do
    attrs = %{
      race: request.race,
      sex: request.sex,
      labels: request.labels,
      values: request.values,
      bones: request.bones,
      visuals: Customization.visuals(index, request.labels, request.values)
    }

    case save.(character, attrs) do
      {:ok, updated} -> {:ok, updated}
      {:error, reason} -> {:error, {:not_saved, reason}}
    end
  end

  # -- checks ---------------------------------------------------------------------------

  # `ctx.at_stylist?` when given (tests), else the session's last stylist (`at_stylist?/1`).
  defp check_at_stylist(ctx) do
    at? = Map.get_lazy(ctx, :at_stylist?, fn -> at_stylist?(Map.get(ctx, :session) || %{}) end)
    if at?, do: :ok, else: {:error, :not_at_a_stylist}
  end

  defp check_shape(%{labels: labels, values: values, bones: bones}) do
    cond do
      length(labels) != length(values) -> {:error, :counts_differ}
      length(labels) > @max_pairs -> {:error, :too_many_values}
      length(bones) > @max_bones -> {:error, :too_many_bones}
      not Enum.all?(bones, &(&1 >= @min_bone and &1 <= @max_bone)) -> {:error, :bone_out_of_range}
      length(Enum.uniq(labels)) != length(labels) -> {:error, :repeated_label}
      true -> :ok
    end
  end

  defp check_race(character, request, index) do
    faction = character.faction_id

    cond do
      race_row(request.race, faction) == nil ->
        {:error, :race_not_of_faction}

      Customization.pickable(index) == %{} ->
        {:error, :unknown_race_or_sex}

      # A new race or sex must be a body character creation offers the faction (Chua are men
      # only), and one the character's class can be.
      (request.race != character.race or request.sex != character.sex) and
          not creatable?(faction, request.race, request.sex, nil) ->
        {:error, :unknown_race_or_sex}

      (request.race != character.race or request.sex != character.sex) and
          not creatable?(faction, request.race, request.sex, character.class) ->
        {:error, :race_not_of_class}

      (request.race != character.race or request.sex != character.sex) and
          not request.use_service_tokens ->
        {:error, :race_or_sex_needs_tokens}

      true ->
        :ok
    end
  end

  defp check_pairs(character, request, pairs, changed, index) do
    faction = character.faction_id
    wearable = Customization.pickable(index)
    # A new race or sex wears every value, kept or changed, on its own body.
    new_body? = request.race != character.race or request.sex != character.sex

    Enum.reduce_while(pairs, :ok, fn {label, value} = pair, :ok ->
      label_faction = Store.customization_label_faction(label)
      new? = pair in changed

      cond do
        label_faction != 0 and label_faction != faction ->
          {:halt, {:error, {:label_of_other_faction, label}}}

        new? and Store.customization_selection(label, value) == :error and
            value not in Map.get(wearable, label, []) ->
          {:halt, {:error, {:not_for_sale, label, value}}}

        (new? or new_body?) and not wearable?(wearable, label, value) ->
          {:halt, {:error, {:not_wearable, label, value}}}

        true ->
          {:cont, :ok}
      end
    end)
  end

  # The client sends the labels of its race and sex's index, the same ones the character was
  # created with; with the same race and sex, a label it has must not go missing. A stored
  # label the index does not have is one the client never sends (v1.2.6's starter characters
  # had race 0's and the other faction's labels): it does not count, and the save leaves it out.
  defp check_no_dropped_labels(character, request, index) do
    {old, _bones} = stored(character)
    pickable = Customization.pickable(index)

    dropped =
      if request.race == character.race and request.sex == character.sex,
        do: for({l, _} <- old, Map.has_key?(pickable, l), do: l) -- request.labels,
        else: []

    if dropped == [], do: :ok, else: {:error, {:labels_dropped, dropped}}
  end

  defp check_something_changed(character, request, changed) do
    if changed == [] and request.race == character.race and request.sex == character.sex and
         not bones_changed?(character, request),
       do: {:error, :no_changes},
       else: :ok
  end

  # A label the body's index does not have never gets here (`index_labels/3` leaves it out, or it
  # is the other faction's and refused); with no list for it, any value would do.
  defp wearable?(wearable, label, value) do
    case Map.get(wearable, label) do
      nil -> true
      list -> value in list
    end
  end

  # The enabled CharacterCustomization race row (flag 0x4) of a race for a faction:
  # `{label, value}`, or nil.
  defp race_row(race, faction) do
    Store.list(:character_customizations)
    |> Enum.find_value(fn row ->
      flags = Map.get(row, :flags, 0)

      if Map.get(row, :raceId) == race and Bitwise.band(flags, 0x4) != 0 and
           Bitwise.band(flags, 0x2) != 0 and
           Bitwise.band(flags, 0x1) == 0 and
           Store.customization_label_faction(row.characterCustomizationLabelId00) == faction do
        {row.characterCustomizationLabelId00, row.value00}
      end
    end)
  end

  # An enabled CharacterCreation row of the faction, race and sex (and class, unless nil).
  defp creatable?(faction, race, sex, class) do
    Enum.any?(Store.get_all_character_creations(), fn row ->
      Map.get(row, :enabled) in [true, 1] and Map.get(row, :factionId) == faction and
        Map.get(row, :raceId) == race and Map.get(row, :sex) == sex and
        (class == nil or Map.get(row, :classId) == class)
    end)
  end

  # -- price ----------------------------------------------------------------------------

  defp stored(character) do
    case character do
      %{appearance: %{labels: labels, values: values, bones: bones}}
      when is_list(labels) and is_list(values) ->
        {Enum.zip(labels, values), bones || []}

      _ ->
        {[], []}
    end
  end

  defp changed_pairs(character, pairs) do
    {old, _bones} = stored(character)
    pairs -- old
  end

  # A slider missing from either list is at its default, 0 (a character stored with no bones,
  # or a shorter list than the client sends, has not moved them).
  defp bones_changed?(character, request) do
    {_pairs, old_bones} = stored(character)
    size = max(length(old_bones), length(request.bones))

    pad = fn bones ->
      Enum.map(bones, &(&1 * 1.0)) ++ List.duplicate(0.0, size - length(bones))
    end

    pad.(old_bones) != pad.(request.bones)
  end

  defp credit_cost(character, request, changed) do
    labels =
      Enum.reduce(changed, 0, fn {label, value}, sum ->
        case Store.customization_selection(label, value) do
          {:ok, %{cost: cost}} -> sum + cost
          :error -> sum
        end
      end)

    face_changed? = Enum.any?(changed, fn {label, _} -> label in @face_labels end)

    if bones_changed?(character, request) and not face_changed?,
      do: labels + formula(1175, 0),
      else: labels
  end

  defp token_cost(character, request) do
    if request.race != character.race or request.sex != character.sex do
      {label, value} = race_row(request.race, character.faction_id)

      case Store.customization_selection(label, value) do
        {:ok, %{cost: cost}} -> cost
        :error -> 0
      end
    else
      formula(1176, 10)
    end
  end

  defp formula(id, default) do
    case Store.get_game_formula(id) do
      {:ok, %{dataint0: n}} when is_integer(n) -> n
      _ -> default
    end
  end

  # -- charge ---------------------------------------------------------------------------

  # {:ok, charged}: :none, {:credits, n, packets} or {:tokens, n, packets}.
  defp charge(_ctx, {_kind, 0}), do: {:ok, :none}

  defp charge(ctx, {:credits, credits}) do
    case Inventory.modify_currency(ctx.character.id, :gold, -credits) do
      {:ok, currency} ->
        {:ok, {:credits, credits, [ServerCombatReward.currency(1, currency.gold)], currency.gold}}

      {:error, :insufficient_funds} ->
        {:error, :insufficient_funds}

      {:error, reason} ->
        {:error, {:charge_failed, reason}}
    end
  end

  defp charge(ctx, {:tokens, tokens}) do
    if BezgelorWorld.Storefront.Mode.free?() do
      {:ok, :none}
    else
      case Currencies.spend(ctx.account_id, @service_token, tokens, "stylist",
             actor: "character #{ctx.character.id}"
           ) do
        {:ok, _balance, packets} -> {:ok, {:tokens, tokens, packets}}
        {:error, :insufficient_funds} -> {:error, :not_enough_tokens}
        {:error, reason} -> {:error, {:charge_failed, reason}}
      end
    end
  end

  # The credit spend, sent once the transaction has committed.
  defp economy(character, {:credits, credits, _packets, gold}) do
    BezgelorWorld.EconomyEvents.currency(character.id, 1, -credits, gold, :stylist)
  end

  defp economy(_character, _charged), do: :ok

  defp charged_packets(:none), do: []
  defp charged_packets({_kind, _amount, packets}), do: packets
  defp charged_packets({_kind, _amount, packets, _gold}), do: packets

  @doc "How long after a race or sex change the player goes back to character select, in ms."
  @spec relog_ms() :: non_neg_integer()
  def relog_ms, do: Application.get_env(:bezgelor_world, :stylist_relog_ms, @relog_ms)

  defp charged_amount(:none), do: :free
  defp charged_amount({kind, amount, _packets}), do: {kind, amount}
  defp charged_amount({kind, amount, _packets, _gold}), do: {kind, amount}
end

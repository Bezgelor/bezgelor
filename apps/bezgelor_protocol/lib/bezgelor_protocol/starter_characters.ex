defmodule BezgelorProtocol.StarterCharacters do
  @moduledoc """
  Ready-made characters on a disposable test world (Arboria; docs/design/test-world.md,
  "Ready-made characters"): every class in both factions at level 3, so that a tester does not
  have to create any.

  Each one goes through `CharacterCreateHandler.create/2`, the creation path of the game, with a
  Veteran row of CharacterCreation: the row's level, gear and start place are what a player who
  picks the Veteran start gets.

  Only where `allowed?/0` says so: an instance marked disposable, with its own name, on a database
  carrying the disposable marker. Anything unreadable counts as no. `INSTANCE_STARTER_CHARACTERS=off`
  stops the automatic creation.

  * **At arrival** (`on_arrival/2`, from `BezgelorProtocol.Handoff.Entry`): only for an account
    that has never had a character on this realm, deleted ones included. So it happens once,
    deleting them does not bring them back, and an account with characters of its own gets none.
    A wipe of the test world starts over.
  * **By staff** (`staff_create/1`): adds the class and faction pairs the account lacks now.
  """

  alias BezgelorCore.Realm
  alias BezgelorData.Store
  alias BezgelorDb.{Accounts, Characters, DatabaseIdentity}
  alias BezgelorProtocol.Handler.{CharacterCreateHandler, CharacterListHandler}
  alias BezgelorProtocol.Packets.World.{ClientCharacterCreate, ServerCharacterList}

  require Logger

  @veteran_start 3
  @factions [167, 166]
  @paths [0, 1, 2, 3]
  # How long an arrival waits for the characters before it goes on without them.
  @arrival_timeout_ms 10_000
  @name_attempts 8
  @look_attempts 50
  # The bone sliders of a race and sex, as many as on the characters players made in the client (an
  # aggregate of the live database, 2026-12-08: one length per combination). All at 0.0, their middle:
  # a face with nothing moved.
  @bone_counts %{{1, 0} => 48, {1, 1} => 46, {3, 0} => 48, {3, 1} => 46, {4, 0} => 46, {4, 1} => 46,
                 {5, 0} => 46, {5, 1} => 46, {12, 0} => 48, {12, 1} => 41, {13, 0} => 46, {16, 0} => 46,
                 {16, 1} => 46}
  # A combination no character has: none of the creation rows today (tested).
  @default_bones 48

  @starts ~w(Al Bar Bel Bren Cal Cor Dal Dar El Fen Gal Har Hel Jor Kal Kel Lan Lor Mar Mer Nor Or
             Per Quin Ral Ren Sar Sel Tal Tor Val Var Wen Yor Zan Zel)
  @middles ["", "", "", "a", "e", "i", "o", "an", "en", "ar"]
  @ends ~w(da dan din dor las len lin lo mar mir na nor ra ric rin ro th tor va ven vin wyn)

  @doc "Whether this node is a disposable test world where characters may be made for accounts."
  @spec allowed?() :: boolean()
  def allowed? do
    Realm.disposable?() and Realm.label() not in [nil, "production"] and
      DatabaseIdentity.marked_disposable?()
  rescue
    _ -> false
  catch
    :exit, _ -> false
  end

  @doc "Whether an arrival gets its characters: `allowed?/0` and the switch not off."
  @spec enabled?() :: boolean()
  def enabled?, do: Realm.instance()[:starter_characters] != false and allowed?()

  @doc """
  The characters of an account arriving on the test world. Always `:ok`: a failure is logged, and
  after `timeout:` the arrival goes on while the creation finishes on its own. Options `timeout:`
  and `create:` (the creation function) are for tests.
  """
  @spec on_arrival(pos_integer(), keyword()) :: :ok
  def on_arrival(account_id, opts \\ []) do
    if enabled?() do
      {pid, ref} = spawn_monitor(fn -> once(account_id, opts) end)

      receive do
        {:DOWN, ^ref, :process, ^pid, :normal} ->
          :ok

        {:DOWN, ^ref, :process, ^pid, reason} ->
          Logger.error("[Starters] account #{account_id}: creation stopped: #{inspect(reason)}")
      after
        Keyword.get(opts, :timeout, @arrival_timeout_ms) ->
          Process.demonitor(ref, [:flush])
          Logger.warning("[Starters] account #{account_id}: still creating, arrival goes on")
      end
    end

    :ok
  end

  @doc """
  Staff: creates the class and faction pairs an account (id or email) lacks on this realm. Run it
  on the running server (`bezgelor-release --instance arboria remote`):

      BezgelorProtocol.StarterCharacters.staff_create("tester@example.com")
  """
  @spec staff_create(pos_integer() | String.t()) ::
          {:ok, non_neg_integer()} | {:error, :not_a_test_world | :no_account}
  def staff_create(who) do
    with true <- allowed?() || {:error, :not_a_test_world},
         %{id: id} <- find_account(who) || {:error, :no_account} do
      locked(id, fn -> {:ok, create_missing(id, [])} end)
    end
  end

  defp find_account(id) when is_integer(id),
    do: BezgelorDb.Repo.get(BezgelorDb.Schema.Account, id)

  defp find_account(email) when is_binary(email), do: Accounts.get_by_email(email)

  # One creation at a time per account (a test world is one node), so that two arrivals at the
  # same moment make one set.
  defp locked(account_id, fun),
    do: :global.trans({{__MODULE__, account_id}, self()}, fun, [node()])

  defp once(account_id, opts) do
    locked(account_id, fn ->
      if not Characters.ever_had_character?(account_id, Realm.id()),
        do: create_missing(account_id, opts)
    end)
  end

  defp create_missing(account_id, opts) do
    create = Keyword.get(opts, :create, &CharacterCreateHandler.create/2)

    have =
      account_id
      |> Characters.list_characters(Realm.id())
      |> MapSet.new(&{&1.faction_id, &1.class})

    missing = Enum.reject(plan(), &MapSet.member?(have, {&1.faction, &1.class}))

    free =
      max(
        CharacterListHandler.account_slots(account_id) -
          Characters.count_characters(account_id, Realm.id()),
        0
      )

    if length(missing) > free do
      Logger.warning(
        "[Starters] account #{account_id}: #{free} free slots for #{length(missing)} characters"
      )
    end

    made =
      missing
      |> Enum.take(free)
      |> Enum.count(&create_one(account_id, &1, create, @name_attempts))

    Logger.info(
      "[Starters] account #{account_id}: #{made} of #{length(missing)} characters created"
    )

    made
  end

  # Every class in both factions, in a random order of paths: each faction has all four, and the
  # two left over in one faction are the two the other does not repeat, so each path is used
  # three times in all.
  defp plan do
    {first, second} = @paths |> Enum.shuffle() |> Enum.split(2)

    for {faction, extra} <- Enum.zip(@factions, [first, second]),
        {class, path} <- Enum.zip(classes(faction), Enum.shuffle(@paths ++ extra)) do
      %{faction: faction, class: class, path: path}
    end
  end

  defp classes(faction),
    do:
      rows()
      |> Enum.filter(&(&1.factionId == faction))
      |> Enum.map(& &1.classId)
      |> Enum.uniq()
      |> Enum.sort()

  # The Veteran rows anyone may use: enabled, free, and not held behind an entitlement.
  defp rows do
    Enum.filter(Store.get_all_character_creations(), fn row ->
      row.characterCreationStartEnum == @veteran_start and row.enabled == true and
        row.entitlementIdRequired == 0 and BezgelorProtocol.CreationStart.cost(row) == nil
    end)
  end

  defp create_one(_account_id, _slot, _create, 0), do: false

  defp create_one(account_id, slot, create, attempts) do
    row = pick_row(slot)
    {labels, values, bones} = appearance(row.raceId, row.sex, row.factionId)

    packet = %ClientCharacterCreate{
      character_creation_id: row.id,
      name: name(),
      path: slot.path,
      labels: labels,
      values: values,
      bones: bones
    }

    case create.(account_id, packet) do
      {:ok, _character} ->
        true

      {:error, :name_taken} ->
        create_one(account_id, slot, create, attempts - 1)

      {:error, reason} ->
        failed(account_id, slot, reason)
    end
  rescue
    error -> failed(account_id, slot, Exception.message(error))
  catch
    :exit, reason -> failed(account_id, slot, reason)
  end

  defp failed(account_id, slot, reason) do
    Logger.error(
      "[Starters] account #{account_id}: class #{slot.class} of faction #{slot.faction} not created: #{inspect(reason)}"
    )

    false
  end

  # A race at random among those of the class and faction, then a sex among the race's rows.
  defp pick_row(slot) do
    rows = Enum.filter(rows(), &(&1.factionId == slot.faction and &1.classId == slot.class))
    race = rows |> Enum.map(& &1.raceId) |> Enum.uniq() |> Enum.random()
    of_race = Enum.filter(rows, &(&1.raceId == race))
    sex = of_race |> Enum.map(& &1.sex) |> Enum.uniq() |> Enum.random()
    Enum.find(of_race, &(&1.sex == sex))
  end

  @doc false
  # The look a starter of a race, sex and faction gets: its pairs, no more than the character list
  # can carry, and its bone sliders. Public for the test over every row.
  def appearance(race, sex, faction) do
    index = BezgelorProtocol.Customization.index(race, sex, faction)
    {labels, values} = look(index)
    {labels, values} = fit(index, Enum.zip(labels, values)) |> Enum.unzip()
    {labels, values, List.duplicate(0.0, Map.get(@bone_counts, {race, sex}, @default_bones))}
  end

  # Too many pairs: leave out, from the highest label down, those no body slot needs.
  defp fit(index, pairs) do
    if length(pairs) <= ServerCharacterList.max_look_pairs() do
      pairs
    else
      slots = &filled_slots(index, Enum.map(&1, fn p -> elem(p, 0) end), Enum.map(&1, fn p -> elem(p, 1) end))
      all = slots.(pairs)

      spare =
        pairs
        |> Enum.reverse()
        |> Enum.find(List.last(pairs), &MapSet.equal?(slots.(List.delete(pairs, &1)), all))

      fit(index, List.delete(pairs, spare))
    end
  end

  # A value for every label of the race, sex and faction, each from the values it can pick
  # (BezgelorProtocol.Customization.pickable/1, of the index built once per look). Some body slots need a particular
  # pair of values, so a draw that leaves out a slot the first values fill is drawn again; the first values are the
  # last resort.
  defp look(index) do
    allowed = BezgelorProtocol.Customization.pickable(index) |> Enum.sort()
    labels = Enum.map(allowed, &elem(&1, 0))
    first = Enum.map(allowed, fn {_label, [value | _]} -> value end)
    needed = filled_slots(index, labels, first)

    values =
      Stream.repeatedly(fn -> Enum.map(allowed, fn {_label, list} -> Enum.random(list) end) end)
      |> Stream.take(@look_attempts)
      |> Enum.find(first, &MapSet.subset?(needed, filled_slots(index, labels, &1)))

    {labels, values}
  end

  defp filled_slots(index, labels, values),
    do: BezgelorProtocol.Customization.visuals(index, labels, values) |> MapSet.new(& &1.slot)

  defp name, do: part() <> " " <> part()

  defp part, do: Enum.random(@starts) <> Enum.random(@middles) <> Enum.random(@ends)
end

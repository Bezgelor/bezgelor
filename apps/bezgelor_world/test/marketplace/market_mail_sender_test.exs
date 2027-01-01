defmodule BezgelorWorld.Marketplace.MarketMailSenderTest do
  @moduledoc """
  The mail of the commodity exchange and of the auction house has the client's own sender types for them
  (4 and 5), not that of a game master's mail (2), which the client marks and sorts above all other mail.
  """
  use ExUnit.Case, async: false

  import BezgelorWorld.MailFixtures, except: [ctx: 1, ctx: 2]

  alias BezgelorDb.{Mail, Repo}
  alias BezgelorDb.Marketplace.Mailer
  alias BezgelorWorld.Mail.Rules

  @moduletag :database

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})
    {:ok, player: player("Trader")}
  end

  defp deliver(p, kind) do
    now = DateTime.utc_now()

    {:ok, [mail]} =
      Repo.transaction(fn ->
        Mailer.deliver(p.character.id, kind, credits: 500, subject: "Sold", now: now)
      end)

    {mail, Rules.to_wire(Repo.preload(mail, :attachments), now)}
  end

  for {kind, type, name} <- [
        {:commodity, 4, "Commodities Exchange"},
        {:auction, 5, "Auction House"}
      ] do
    test "#{name}: its own sender type, and the identity that gives its name", %{player: p} do
      {mail, wire} = deliver(p, unquote(kind))
      assert {mail.sender_type, mail.sender_name} == {unquote(type), unquote(name)}
      assert mail.sender_id == Rules.system_identity(Mail.sender_for_name(unquote(name)).id)

      assert wire.sender_type == unquote(type)
      assert wire.sender == {Rules.realm_id(), mail.sender_id}
      assert wire.from_creature_id == 0
      assert wire.currency_sent_amount == 500
      refute Rules.returnable?(mail)
    end
  end
end

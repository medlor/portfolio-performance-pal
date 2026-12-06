package pal;

import java.nio.file.*;
import java.util.*;
import name.abuchen.portfolio.model.*;

/** A PDF-created definition carries PP-extracted identity and owns exactly the admitted linked purchases. */
class PdfSecurityCreatedOracle {
    static void check(boolean value, String message) { if (!value) throw new AssertionError(message); }
    public static void main(String[] args) throws Exception {
        var before = Core.load(Path.of(args[0])); var after = Core.load(Path.of(args[1]));
        int purchases = Integer.parseInt(args[2]);
        var original = new HashSet<>(before.getSecurities().stream().map(Security::getUUID).toList());
        var added = after.getSecurities().stream().filter(s -> !original.contains(s.getUUID())).toList();
        check(added.size() == 1, "exactly one new security shared by the document");
        var security = added.getFirst();
        check(security.getName().startsWith("Synthetic Euro Instrument") && security.getCurrencyCode().equals("EUR"), "extracted name and currency");
        check("DE0000000001".equals(security.getIsin()) && "TEST01".equals(security.getWkn()) && security.getTickerSymbol() == null, "extracted identifiers only");
        var p = after.getPortfolios().getFirst(); var a = after.getAccounts().getFirst();
        var trades = p.getTransactions().stream().filter(t -> t.getSecurity() == security).toList();
        var payments = a.getTransactions().stream().filter(t -> t.getSecurity() == security).toList();
        check(trades.size() == purchases && payments.size() == purchases, "linked purchase pairs");
        for (var t : trades) {
            check(t.getType() == PortfolioTransaction.Type.BUY, "upstream buy type");
            var c = (AccountTransaction)t.getCrossEntry().getCrossTransaction(t);
            check(payments.contains(c) && t.getCrossEntry().getCrossOwner(t) == a && c.getAmount() == t.getAmount(), "reciprocal owners and booked amount");
        }
        p.getTransactions().removeAll(trades); a.getTransactions().removeAll(payments); after.removeSecurity(security);
        check(Arrays.equals(Core.semanticState(before),Core.semanticState(after)), "all unrelated definitions and complete supported state preserved");
        System.out.println("PASS PDF-created security reloads with extracted identity, " + purchases + " linked purchase(s) and complete unrelated state preservation");
    }
}

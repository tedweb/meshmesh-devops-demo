/**
Generates storefront order history for every buyer account on the store by reusing
SDO_SCOM_OrderSummaryGeneratorCtrl.generateRandomOrders - the same entry point the
sdo_scom_orderSummaryGenerator LWC calls from the Account record page.

generateRandomOrders sets a savepoint per call and Apex allows only 5 savepoints per
transaction, so each buyer account is handled in its own queued job instead of a loop.
 */
public with sharing class SDO_SCOM_OrderSummaryBulkGenerator implements Queueable {

    // System.enqueueJob accepts at most 50 jobs per transaction.
    private static final Integer MAX_BUYERS_PER_RUN = 50;

    private final Id accountId;
    private final Id contactId;
    private final Integer numberOfOrders;
    private final Integer monthsBack;

    public SDO_SCOM_OrderSummaryBulkGenerator(Id accountId, Id contactId, Integer numberOfOrders, Integer monthsBack) {
        this.accountId = accountId;
        this.contactId = contactId;
        this.numberOfOrders = numberOfOrders;
        this.monthsBack = monthsBack;
    }

    public void execute(QueueableContext context) {
        try {
            String result = SDO_SCOM_OrderSummaryGeneratorCtrl.generateRandomOrders(
                accountId,
                contactId,
                numberOfOrders,
                monthsBack
            );
            System.debug('SDO_SCOM_OrderSummaryBulkGenerator: Account ' + accountId + ' - ' + result);
        } catch (Exception e) {
            // One unentitled or misconfigured buyer must not stop the rest of the queue.
            System.debug(
                LoggingLevel.WARN,
                'SDO_SCOM_OrderSummaryBulkGenerator: Skipped account ' + accountId + ' - ' + e.getMessage()
            );
        }
    }

    /**
    Queues one job per buyer account that has no order history yet, and returns how
    many were queued. Re-running picks up anything skipped by the per-run cap.
     */
    public static Integer enqueueForAllBuyers(Integer numberOfOrders, Integer monthsBack) {
        if (numberOfOrders == null || numberOfOrders < 1 || numberOfOrders > 10) {
            throw new IllegalArgumentException('numberOfOrders must be between 1 and 10.');
        }
        if (monthsBack == null || monthsBack < 1 || monthsBack > 10) {
            throw new IllegalArgumentException('monthsBack must be between 1 and 10.');
        }

        Map<Id, Id> contactByAccountId = resolveBuyers();

        if (contactByAccountId.isEmpty()) {
            System.debug('SDO_SCOM_OrderSummaryBulkGenerator: No buyer accounts need order history - nothing queued.');
            return 0;
        }

        Integer enqueued = 0;
        for (Id buyerAccountId : contactByAccountId.keySet()) {
            if (enqueued == MAX_BUYERS_PER_RUN) {
                System.debug(
                    LoggingLevel.WARN,
                    'SDO_SCOM_OrderSummaryBulkGenerator: Hit the ' + MAX_BUYERS_PER_RUN + ' job limit - ' +
                    (contactByAccountId.size() - enqueued) + ' buyer account(s) left for the next run.'
                );
                break;
            }

            System.enqueueJob(new SDO_SCOM_OrderSummaryBulkGenerator(
                buyerAccountId,
                contactByAccountId.get(buyerAccountId),
                numberOfOrders,
                monthsBack
            ));
            enqueued++;
        }

        return enqueued;
    }

    /**
    Maps each store buyer account that still needs order history to the contact the
    orders should be placed under, preferring a contact with an active community user
    so the orders surface on the storefront for a buyer who can actually log in.
     */
    private static Map<Id, Id> resolveBuyers() {
        Set<Id> storeBuyerGroupIds = new Set<Id>();
        for (WebStoreBuyerGroup wsbg : [SELECT BuyerGroupId FROM WebStoreBuyerGroup]) {
            storeBuyerGroupIds.add(wsbg.BuyerGroupId);
        }

        if (storeBuyerGroupIds.isEmpty()) {
            return new Map<Id, Id>();
        }

        Set<Id> accountIds = new Set<Id>();
        for (BuyerGroupMember bgm : [SELECT BuyerId FROM BuyerGroupMember WHERE BuyerGroupId IN :storeBuyerGroupIds]) {
            accountIds.add(bgm.BuyerId);
        }

        // Leave buyers that already have order summaries alone so the task is re-runnable.
        for (AggregateResult ar : [
            SELECT AccountId FROM OrderSummary WHERE AccountId IN :accountIds GROUP BY AccountId
        ]) {
            accountIds.remove((Id) ar.get('AccountId'));
        }

        if (accountIds.isEmpty()) {
            return new Map<Id, Id>();
        }

        Map<Id, Id> contactByAccountId = new Map<Id, Id>();
        for (User communityUser : [
            SELECT ContactId, Contact.AccountId
            FROM User
            WHERE IsActive = true
            AND ContactId != null
            AND Contact.AccountId IN :accountIds
            ORDER BY CreatedDate ASC
        ]) {
            if (!contactByAccountId.containsKey(communityUser.Contact.AccountId)) {
                contactByAccountId.put(communityUser.Contact.AccountId, communityUser.ContactId);
            }
        }

        Set<Id> accountsWithoutBuyerUser = new Set<Id>(accountIds);
        accountsWithoutBuyerUser.removeAll(contactByAccountId.keySet());

        if (!accountsWithoutBuyerUser.isEmpty()) {
            for (Contact con : [
                SELECT Id, AccountId
                FROM Contact
                WHERE AccountId IN :accountsWithoutBuyerUser
                ORDER BY Name ASC
            ]) {
                if (!contactByAccountId.containsKey(con.AccountId)) {
                    contactByAccountId.put(con.AccountId, con.Id);
                }
            }
        }

        return contactByAccountId;
    }
}
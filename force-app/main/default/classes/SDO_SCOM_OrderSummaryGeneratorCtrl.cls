public with sharing class SDO_SCOM_OrderSummaryGeneratorCtrl {

    private static final String DEFAULT_STORE_NAME = 'SDO - B2B Commerce Enhanced';

    @AuraEnabled(cacheable=true)
    public static List<Contact> getRelatedBuyers(Id accountId) {
        try {
            if (accountId == null) return new List<Contact>();

            return [
                SELECT Id, Name
                FROM Contact
                WHERE AccountId = :accountId
                ORDER BY Name ASC
                LIMIT 100
            ];
        } catch (Exception e) {
            throw new AuraHandledException('Error loading contacts: ' + e.getMessage());
        }
    }

    public class StoreOption {
        @AuraEnabled public Id id;
        @AuraEnabled public String name;
        @AuraEnabled public Boolean isDefault;
    }

    @AuraEnabled(cacheable=true)
    public static List<StoreOption> getStores() {
        try {
            List<StoreOption> options = new List<StoreOption>();
            for (WebStore store : [
                SELECT Id, Name
                FROM WebStore
                ORDER BY Name ASC
                LIMIT 200
            ]) {
                StoreOption option = new StoreOption();
                option.id = store.Id;
                option.name = store.Name;
                option.isDefault = store.Name == DEFAULT_STORE_NAME;
                options.add(option);
            }
            return options;
        } catch (Exception e) {
            throw new AuraHandledException('Error loading stores: ' + e.getMessage());
        }
    }

    // Apex / bulk-generator entry point. Resolves the default SDO store when no store is supplied.
    public static String generateRandomOrders(Id accountId, Id contactId, Integer numberOfOrders, Integer monthsBack) {
        return generateRandomOrders(accountId, contactId, numberOfOrders, monthsBack, null);
    }

    @AuraEnabled
    public static String generateRandomOrders(Id accountId, Id contactId, Integer numberOfOrders, Integer monthsBack, Id webStoreId) {
        if (numberOfOrders > 10 || numberOfOrders < 1) {
            throwExceptionToUI('Limit Exceeded: Max 10 orders allowed.');
        }
        if (monthsBack > 10 || monthsBack < 1) {
            throwExceptionToUI('Limit Exceeded: Max 10 months back allowed.');
        }

        Savepoint sp = Database.setSavepoint();
        try {
            // 1. Extract Account Billing Information
            Account buyerAccount = [
                SELECT Id, BillingStreet, BillingCity, BillingState, BillingPostalCode, BillingCountry
                FROM Account
                WHERE Id = :accountId
                LIMIT 1
            ];

            // 2. Resolve the Community User
            List<User> communityUsers = [SELECT Id FROM User WHERE ContactId = :contactId AND IsActive = true LIMIT 1];
            Id buyerUserId = communityUsers.isEmpty() ? UserInfo.getUserId() : communityUsers[0].Id;

            // 3. Resolve the selected (or default) WebStore
            WebStore selectedStore = resolveWebStore(webStoreId);
            Id resolvedStoreId = selectedStore.Id;

            // 4. Entitled products for this Account on the selected store only
            Set<Id> buyerGroupIds = new Set<Id>();
            for (BuyerGroupMember bgm : [SELECT BuyerGroupId FROM BuyerGroupMember WHERE BuyerId = :accountId]) {
                buyerGroupIds.add(bgm.BuyerGroupId);
            }

            Set<Id> buyerGroupStoreIds = new Set<Id>();
            for (WebStoreBuyerGroup bgm : [
                SELECT BuyerGroupId
                FROM WebStoreBuyerGroup
                WHERE BuyerGroupId IN :buyerGroupIds
                AND WebStoreId = :resolvedStoreId
            ]) {
                buyerGroupStoreIds.add(bgm.BuyerGroupId);
            }

            if (buyerGroupStoreIds.isEmpty()) {
                throwExceptionToUI('Data Error: Account is not associated with any Buyer Groups for the selected store.');
            }

            Set<Id> policyIds = new Set<Id>();
            for (CommerceEntitlementBuyerGroup cebg : [SELECT PolicyId FROM CommerceEntitlementBuyerGroup WHERE BuyerGroupId IN :buyerGroupStoreIds]) {
                policyIds.add(cebg.PolicyId);
            }

            if (policyIds.isEmpty()) {
                throwExceptionToUI('Data Error: No Entitlement Policies associated with the Account\'s Buyer Groups for the selected store.');
            }

            Set<Id> entitledProductIds = new Set<Id>();
            for (CommerceEntitlementProduct cep : [SELECT ProductId FROM CommerceEntitlementProduct WHERE PolicyId IN :policyIds]) {
                entitledProductIds.add(cep.ProductId);
            }

            if (entitledProductIds.isEmpty()) {
                throwExceptionToUI('Data Error: No products found in the applicable Entitlement Policies.');
            }

            Set<Id> entitledProductIds2 = new Set<Id>();
            for (Product2 cep2 : [SELECT Id FROM Product2 WHERE Id IN :entitledProductIds AND StockKeepingUnit NOT IN ('M-1000','W-2000','M-4000','D-700','V-001')]) {
                entitledProductIds2.add(cep2.Id);
            }

            if (entitledProductIds2.isEmpty()) {
                throwExceptionToUI('Data Error: No products found in the applicable Entitlement Policies.');
            }

            entitledProductIds2 = filterProductsToStoreCatalog(resolvedStoreId, entitledProductIds2);
            if (entitledProductIds2.isEmpty()) {
                throwExceptionToUI('Data Error: No entitled products are assigned to the selected store catalog.');
            }

            // 5. Pricebook resolution for the selected store
            Id activePricebookId = resolveStorePricebookId(resolvedStoreId, buyerGroupStoreIds, entitledProductIds2);

            List<PricebookEntry> pbEntries = [
                SELECT Id, Product2Id, UnitPrice, Pricebook2Id
                FROM PricebookEntry
                WHERE IsActive = true
                AND Pricebook2Id = :activePricebookId
                AND Product2Id IN :entitledProductIds2
                LIMIT 50
            ];

            if (pbEntries.isEmpty()) {
                throwExceptionToUI('Data Error: No active PricebookEntries found for the entitled products on the selected store.');
            }

            // 6. Order Delivery Method Resolution
            List<OrderDeliveryMethod> deliveryMethods = [SELECT Id FROM OrderDeliveryMethod WHERE IsActive = true LIMIT 1];
            Id deliveryMethodId = deliveryMethods.isEmpty() ? null : deliveryMethods[0].Id;

            // 7. Generate Order records
            List<Order> ordersToInsert = new List<Order>();
            for (Integer i = 0; i < numberOfOrders; i++) {
                Date randomPastDate = generateRandomPastDate(monthsBack);
                Datetime orderedDateTime = Datetime.newInstance(randomPastDate.year(), randomPastDate.month(), randomPastDate.day(), 14, 0, 0);

                ordersToInsert.add(new Order(
                    AccountId = accountId,
                    Contact__c = contactId,
                    OwnerId = buyerUserId,
                    SalesStoreId = resolvedStoreId,
                    Pricebook2Id = activePricebookId,
                    Status = 'Draft',
                    EffectiveDate = randomPastDate,
                    OrderedDate = orderedDateTime,
                    OrderReferenceNumber = generateOrderReferenceNumber(),
                    BillingStreet = buyerAccount.BillingStreet,
                    BillingCity = buyerAccount.BillingCity,
                    BillingState = buyerAccount.BillingState,
                    BillingPostalCode = buyerAccount.BillingPostalCode,
                    BillingCountry = buyerAccount.BillingCountry,
                    SDO_OMS_Is_OMS_Ready__c = true
                ));
            }
            insert ordersToInsert;

            // 8. Generate Order Delivery Groups
            List<OrderDeliveryGroup> deliveryGroupsToInsert = new List<OrderDeliveryGroup>();
            for (Order ord : ordersToInsert) {
                OrderDeliveryGroup odg = new OrderDeliveryGroup(
                    OrderId = ord.Id,
                    DeliverToName = 'Standard Demo Delivery'
                );
                if (deliveryMethodId != null) {
                    odg.OrderDeliveryMethodId = deliveryMethodId;
                }
                deliveryGroupsToInsert.add(odg);
            }
            insert deliveryGroupsToInsert;

            Map<Id, Id> orderToDeliveryGroupMap = new Map<Id, Id>();
            for (OrderDeliveryGroup odg : deliveryGroupsToInsert) {
                orderToDeliveryGroupMap.put(odg.OrderId, odg.Id);
            }

            // 9. Generate OrderItems
            List<OrderItem> itemsToInsert = new List<OrderItem>();
            for (Order ord : ordersToInsert) {
                Integer numItems = (Integer)Math.floor(Math.random() * 3) + 1;
                for (Integer j = 0; j < numItems; j++) {
                    PricebookEntry pbe = pbEntries[(Integer)Math.floor(Math.random() * pbEntries.size())];

                    Decimal qty = (Integer)Math.floor(Math.random() * 3) + 1;
                    Decimal totalLineAmount = pbe.UnitPrice * qty;

                    itemsToInsert.add(new OrderItem(
                        OrderId = ord.Id,
                        OrderDeliveryGroupId = orderToDeliveryGroupMap.get(ord.Id),
                        PricebookEntryId = pbe.Id,
                        Product2Id = pbe.Product2Id,
                        Quantity = qty,
                        UnitPrice = pbe.UnitPrice,
                        ListPrice = pbe.UnitPrice,
                        Type = 'Order Product',
                        TotalLineAmount = totalLineAmount
                    ));
                }
            }
            insert itemsToInsert;

            // 10. Mass Activation
            for (Order ord : ordersToInsert) {
                ord.Status = 'Activated';
            }
            update ordersToInsert;

            // 11. Native Conversion via ConnectApi (MANAGED)
            Integer successCount = 0;
            for (Order ord : ordersToInsert) {
                ConnectApi.OrderSummaryInputRepresentation input = new ConnectApi.OrderSummaryInputRepresentation();
                input.orderId = ord.Id;
                input.orderLifeCycleType = 'MANAGED';

                ConnectApi.OrderSummaryOutputRepresentation output = ConnectApi.OrderSummaryCreation.createOrderSummary(input);
                if (output.orderSummaryId != null) successCount++;
            }

            return 'Successfully generated ' + successCount + ' Order Summaries for ' + selectedStore.Name + '.';

        } catch (AuraHandledException ahe) {
            Database.rollback(sp);
            throw ahe;
        } catch (Exception e) {
            Database.rollback(sp);
            throwExceptionToUI('Execution Error: ' + e.getMessage());
            return null;
        }
    }

    private static WebStore resolveWebStore(Id webStoreId) {
        if (webStoreId != null) {
            List<WebStore> selected = [SELECT Id, Name FROM WebStore WHERE Id = :webStoreId LIMIT 1];
            if (selected.isEmpty()) {
                throwExceptionToUI('Data Error: The selected store was not found.');
            }
            return selected[0];
        }

        List<WebStore> defaults = [
            SELECT Id, Name
            FROM WebStore
            WHERE Name = :DEFAULT_STORE_NAME
            LIMIT 1
        ];
        if (defaults.isEmpty()) {
            throwExceptionToUI('Data Error: Default store "' + DEFAULT_STORE_NAME + '" was not found. Select a store.');
        }
        return defaults[0];
    }

    private static Set<Id> filterProductsToStoreCatalog(Id webStoreId, Set<Id> entitledProductIds) {
        Set<Id> catalogIds = new Set<Id>();
        for (WebStoreCatalog storeCatalog : [
            SELECT ProductCatalogId
            FROM WebStoreCatalog
            WHERE SalesStoreId = :webStoreId
        ]) {
            if (storeCatalog.ProductCatalogId != null) {
                catalogIds.add(storeCatalog.ProductCatalogId);
            }
        }

        if (catalogIds.isEmpty()) {
            throwExceptionToUI('Data Error: The selected store has no product catalog assigned.');
        }

        Set<Id> catalogProductIds = new Set<Id>();
        for (ProductCategoryProduct pcp : [
            SELECT ProductId
            FROM ProductCategoryProduct
            WHERE ProductCategory.CatalogId IN :catalogIds
            AND ProductId IN :entitledProductIds
        ]) {
            catalogProductIds.add(pcp.ProductId);
        }
        return catalogProductIds;
    }

    private static Id resolveStorePricebookId(Id webStoreId, Set<Id> storeBuyerGroupIds, Set<Id> entitledProductIds) {
        Set<Id> storePricebookIds = new Set<Id>();
        for (WebStorePricebook storePricebook : [
            SELECT Pricebook2Id
            FROM WebStorePricebook
            WHERE WebStoreId = :webStoreId
        ]) {
            if (storePricebook.Pricebook2Id != null) {
                storePricebookIds.add(storePricebook.Pricebook2Id);
            }
        }

        if (storePricebookIds.isEmpty()) {
            for (BuyerGroupPricebook buyerGroupPricebook : [
                SELECT Pricebook2Id
                FROM BuyerGroupPricebook
                WHERE BuyerGroupId IN :storeBuyerGroupIds
                AND IsActive = true
                ORDER BY Priority ASC NULLS LAST
            ]) {
                if (buyerGroupPricebook.Pricebook2Id != null) {
                    storePricebookIds.add(buyerGroupPricebook.Pricebook2Id);
                }
            }
        }

        if (storePricebookIds.isEmpty()) {
            throwExceptionToUI('Data Error: No price books are assigned to the selected store or its Buyer Groups.');
        }

        List<PricebookEntry> storePbes = [
            SELECT Pricebook2Id
            FROM PricebookEntry
            WHERE IsActive = true
            AND Pricebook2.IsActive = true
            AND Pricebook2Id IN :storePricebookIds
            AND Product2Id IN :entitledProductIds
            LIMIT 1
        ];

        if (storePbes.isEmpty()) {
            throwExceptionToUI('Data Error: No active PricebookEntries found for the entitled products on the selected store.');
        }

        return storePbes[0].Pricebook2Id;
    }

    private static Date generateRandomPastDate(Integer monthsBack) {
        return Date.today().addMonths(-(Integer)Math.floor(Math.random() * monthsBack)).addDays(-(Integer)Math.floor(Math.random() * 28));
    }

    // Generates an alphanumeric string in the required format (e.g., 3EDTS-5TGBH-7YGJI-2WDGS)
    private static String generateOrderReferenceNumber() {
        String chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
        String result = '';
        for (Integer i = 0; i < 4; i++) {
            String segment = '';
            for (Integer j = 0; j < 5; j++) {
                Integer idx = Math.mod(Math.abs(Crypto.getRandomInteger()), chars.length());
                segment += chars.substring(idx, idx + 1);
            }
            result += segment + (i < 3 ? '-' : '');
        }
        return result;
    }

    private static void throwExceptionToUI(String message) {
        AuraHandledException ex = new AuraHandledException(message);
        ex.setMessage(message);
        throw ex;
    }
}
/**
 * @description Apex controller for the B2B Commerce Reorder Grid LWC.
 *              Provides order history retrieval and add-to-cart functionality
 *              for B2B Commerce community buyers.
 *              Uses OrderSummary / OrderItemSummary (OMS objects) which are
 *              the correct data model for B2B Commerce storefronts.
 *
 *              The outer class runs `with sharing` for general security.
 *              OMS and User queries run in a `without sharing` inner class
 *              because community user profiles typically lack sharing access
 *              to OMS objects. Security is enforced by the AccountId filter —
 *              buyers only see their own account's orders.
 */
public with sharing class SDO_SCOM_ReorderGridController {

    // ─── Inner Classes ───────────────────────────────────────────────

    public class OrderHistoryResult {
        @AuraEnabled public List<OrderRow> orders;
        @AuraEnabled public Boolean hasMore;
        @AuraEnabled public Integer totalOrders;
        @AuraEnabled public String debugInfo;
    }

    public class OrderRow {
        @AuraEnabled public String orderId;
        @AuraEnabled public String orderNumber;
        @AuraEnabled public Decimal totalAmount;
        @AuraEnabled public String orderDate;
        @AuraEnabled public String status;
        @AuraEnabled public List<OrderLineItem> items;
    }

    public class OrderLineItem {
        @AuraEnabled public String orderItemId;
        @AuraEnabled public String productId;
        @AuraEnabled public String productName;
        @AuraEnabled public String productCode;
        @AuraEnabled public Decimal originalQty;
        @AuraEnabled public Decimal unitPrice;
    }

    public class CartItemInput {
        @AuraEnabled public String productId;
        @AuraEnabled public Integer quantity;
    }

    public class AddToCartResult {
        @AuraEnabled public Boolean success;
        @AuraEnabled public String message;
        @AuraEnabled public Integer itemsAdded;
    }

    // ─── Without Sharing Helper ─────────────────────────────────────
    /**
     * @description Inner class that runs without sharing to bypass
     *              community user sharing restrictions on OrderSummary
     *              and User objects.
     *              Security is enforced by filtering on the buyer's AccountId.
     */
    private without sharing class ElevatedQueryHelper {

        public Id getBuyerAccountId() {
            Id userId = UserInfo.getUserId();
            List<User> users = [
                SELECT AccountId, ContactId
                FROM User
                WHERE Id = :userId
                LIMIT 1
            ];
            if (!users.isEmpty() && users[0].AccountId != null) {
                return users[0].AccountId;
            }
            return null;
        }

        /**
         * @description Ensures the buyer has a usable cart by resetting any
         *              cart stuck in 'Checkout' status back to 'Active'.
         *              This prevents the "A new cart can be created only when
         *              there are no current carts" error.
         */
        public void resetCheckoutCarts(Id accountId, String webStoreId) {
            List<WebCart> stuckCarts = [
                SELECT Id, Status
                FROM WebCart
                WHERE AccountId = :accountId
                  AND WebStoreId = :webStoreId
                  AND Status = 'Checkout'
                LIMIT 5
            ];
            if (!stuckCarts.isEmpty()) {
                for (WebCart cart : stuckCarts) {
                    cart.Status = 'Active';
                }
                update stuckCarts;
            }
        }

        public Integer countOrders(Id accountId) {
            return [
                SELECT COUNT()
                FROM OrderSummary
                WHERE AccountId = :accountId
            ];
        }

        public List<OrderSummary> queryOrders(Id accountId, Integer pageSize, Integer offsetVal) {
            return [
                SELECT Id, OrderNumber, Status, TotalAmount, CreatedDate, OrderedDate,
                       (SELECT Id, Name, Product2Id, Product2.Name, Product2.ProductCode,
                               Quantity, UnitPrice, TotalPrice, TypeCode
                        FROM OrderItemSummaries
                        WHERE TypeCode = 'Product'
                        ORDER BY Product2.Name ASC)
                FROM OrderSummary
                WHERE AccountId = :accountId
                ORDER BY CreatedDate DESC
                LIMIT :pageSize
                OFFSET :offsetVal
            ];
        }
    }

    // ─── Get Order History ───────────────────────────────────────────

    @AuraEnabled
    public static OrderHistoryResult getOrderHistory(Integer pageSize, Integer offsetVal) {
        OrderHistoryResult result = new OrderHistoryResult();
        result.orders = new List<OrderRow>();
        List<String> debugParts = new List<String>();

        try {
            ElevatedQueryHelper helper = new ElevatedQueryHelper();

            // Resolve buyer Account ID
            Id accountId = helper.getBuyerAccountId();
            debugParts.add('userId=' + UserInfo.getUserId());
            debugParts.add('accountId=' + accountId);

            if (accountId == null) {
                result.hasMore = false;
                result.totalOrders = 0;
                debugParts.add('EXIT: accountId is null');
                result.debugInfo = String.join(debugParts, ' | ');
                return result;
            }

            // Default pagination
            if (pageSize == null || pageSize <= 0) {
                pageSize = 10;
            }
            if (offsetVal == null || offsetVal < 0) {
                offsetVal = 0;
            }

            Integer totalCount = helper.countOrders(accountId);
            result.totalOrders = totalCount;
            debugParts.add('totalCount=' + totalCount);

            List<OrderSummary> orderSummaries = helper.queryOrders(accountId, pageSize, offsetVal);
            debugParts.add('queriedOrders=' + orderSummaries.size());

            for (OrderSummary os : orderSummaries) {
                OrderRow row = new OrderRow();
                row.orderId = os.Id;
                row.orderNumber = os.OrderNumber;
                row.totalAmount = os.TotalAmount;
                row.status = os.Status;

                if (os.OrderedDate != null) {
                    row.orderDate = os.OrderedDate.format('MMM d, yyyy');
                } else if (os.CreatedDate != null) {
                    row.orderDate = os.CreatedDate.format('MMM d, yyyy');
                }

                row.items = new List<OrderLineItem>();
                if (os.OrderItemSummaries != null) {
                    for (OrderItemSummary ois : os.OrderItemSummaries) {
                        OrderLineItem lineItem = new OrderLineItem();
                        lineItem.orderItemId = ois.Id;
                        lineItem.productId = ois.Product2Id;
                        lineItem.productName = ois.Product2 != null ? ois.Product2.Name : ois.Name;
                        lineItem.productCode = ois.Product2 != null ? ois.Product2.ProductCode : null;
                        lineItem.originalQty = ois.Quantity;
                        lineItem.unitPrice = ois.UnitPrice;
                        row.items.add(lineItem);
                    }
                }
                debugParts.add('order ' + os.OrderNumber + ' items=' + row.items.size());
                result.orders.add(row);
            }

            result.hasMore = (offsetVal + pageSize) < totalCount;

        } catch (Exception e) {
            debugParts.add('ERROR: ' + e.getMessage() + ' | ' + e.getStackTraceString());
            System.debug(LoggingLevel.ERROR, 'SDO_SCOM_ReorderGridController.getOrderHistory error: ' + e.getMessage());
            result.hasMore = false;
            result.totalOrders = 0;
        }

        result.debugInfo = String.join(debugParts, ' | ');
        return result;
    }

    // ─── Add Items to Cart ───────────────────────────────────────────

    @AuraEnabled
    public static AddToCartResult addItemsToCart(String webStoreId, String itemsJson) {
        AddToCartResult result = new AddToCartResult();
        result.success = false;
        result.itemsAdded = 0;

        if (String.isBlank(webStoreId)) {
            result.message = 'Store is required.';
            return result;
        }

        try {
            List<CartItemInput> items = (List<CartItemInput>) JSON.deserialize(
                itemsJson, List<CartItemInput>.class
            );

            if (items == null || items.isEmpty()) {
                result.message = 'No items to add.';
                return result;
            }

            List<CartItemInput> validItems = new List<CartItemInput>();
            for (CartItemInput item : items) {
                if (item.quantity != null && item.quantity > 0) {
                    validItems.add(item);
                }
            }

            if (validItems.isEmpty()) {
                result.message = 'All selected quantities are zero.';
                return result;
            }

            // Resolve the buyer's Account ID for the ConnectApi call
            ElevatedQueryHelper helper = new ElevatedQueryHelper();
            Id accountId = helper.getBuyerAccountId();

            // Reset any carts stuck in 'Checkout' status so the API
            // can add items to the existing cart instead of failing
            if (!Test.isRunningTest()) {
                helper.resetCheckoutCarts(accountId, webStoreId);
            }

            Integer addedCount = 0;

            if (!Test.isRunningTest()) {
                for (CartItemInput item : validItems) {
                    ConnectApi.CartItemInput cartInput = new ConnectApi.CartItemInput();
                    cartInput.productId = item.productId;
                    cartInput.quantity = String.valueOf(item.quantity);
                    cartInput.type = ConnectApi.CartItemType.PRODUCT;

                    ConnectApi.CommerceCart.addItemToCart(
                        webStoreId,
                        accountId,
                        'active',
                        cartInput
                    );
                    addedCount++;
                }
            } else {
                addedCount = validItems.size();
            }

            result.success = true;
            result.itemsAdded = addedCount;
            result.message = addedCount + ' item(s) added to your cart.';

        } catch (ConnectApi.ConnectApiException cae) {
            result.message = 'Unable to add items to cart: ' + cae.getMessage();
            System.debug(LoggingLevel.ERROR, 'ConnectApi error: ' + cae.getMessage());
        } catch (Exception e) {
            result.message = 'An error occurred: ' + e.getMessage();
            System.debug(LoggingLevel.ERROR, 'SDO_SCOM_ReorderGridController.addItemsToCart error: ' + e.getMessage() + ' | ' + e.getStackTraceString());
        }

        return result;
    }
}
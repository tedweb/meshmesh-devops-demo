/**
 * Lists Salesforce users and updates User.FederationIdentifier.
 * Used to map a Salesforce user to a Slack identity. Federation Id must be
 * unique when populated, and a blank value clears the mapping.
 */
public with sharing class SlackUsersController {
    private static final Integer MAX_USERS = 2000;
    private static final Integer FEDERATION_ID_MAX_LENGTH = 512;

    public class SlackUsersException extends Exception {
    }

    public class SalesforceUser {
        @AuraEnabled
        public Id id;
        @AuraEnabled
        public String name;
        @AuraEnabled
        public String username;
        @AuraEnabled
        public String email;
        @AuraEnabled
        public String federationIdentifier;
        @AuraEnabled
        public Boolean isActive;
        @AuraEnabled
        public String photoUrl;
        @AuraEnabled
        public String title;
        @AuraEnabled
        public String profileName;
    }

    public class UserMapping {
        @AuraEnabled
        public Id salesforceUserId { get; set; }
        @AuraEnabled
        public String slackUserId { get; set; }
    }

    /**
     * Returns Salesforce users ordered by name. Capped at MAX_USERS so the
     * Lightning payload stays bounded in large demo orgs.
     */
    @AuraEnabled
    public static List<SalesforceUser> getSalesforceUsers() {
        List<SalesforceUser> users = new List<SalesforceUser>();
        for (User userRecord : [
            SELECT
                Id,
                Name,
                Username,
                Email,
                FederationIdentifier,
                IsActive,
                SmallPhotoUrl,
                Title,
                Profile.Name
            FROM User
            ORDER BY Name
            LIMIT :MAX_USERS
        ]) {
            users.add(toSalesforceUser(userRecord));
        }
        return users;
    }

    /**
     * Sets or clears one user's Federation Id. A blank value stores null so
     * the user is no longer matched to a Slack identity.
     */
    @AuraEnabled
    public static SalesforceUser updateFederationIdentifier(Id userId, String federationIdentifier) {
        if (userId == null) {
            throw new SlackUsersException('userId is required.');
        }
        if (userId.getSobjectType() != User.SObjectType) {
            throw new SlackUsersException('userId must be a User Id.');
        }

        String federationId = String.isBlank(federationIdentifier) ? null : federationIdentifier.trim();
        if (federationId != null && federationId.length() > FEDERATION_ID_MAX_LENGTH) {
            throw new SlackUsersException(
                'Federation Id must be ' + FEDERATION_ID_MAX_LENGTH + ' characters or fewer.'
            );
        }

        List<User> matches = [
            SELECT Id
            FROM User
            WHERE Id = :userId
            LIMIT 1
        ];
        if (matches.isEmpty()) {
            throw new SlackUsersException('User not found.');
        }

        if (federationId != null) {
            List<User> duplicates = [
                SELECT Id
                FROM User
                WHERE FederationIdentifier = :federationId AND Id != :userId
                LIMIT 1
            ];
            if (!duplicates.isEmpty()) {
                throw new SlackUsersException('That Federation Id is already assigned to another user.');
            }
        }

        Database.SaveResult result = Database.update(
            new User(Id = userId, FederationIdentifier = federationId),
            false
        );
        if (!result.isSuccess()) {
            throw new SlackUsersException(result.getErrors()[0].getMessage());
        }

        return toSalesforceUser(loadUser(userId));
    }

    /**
     * Maps each Salesforce user to a Slack user by setting FederationIdentifier
     * to that Slack user's email. The email is read from Demo Zone in this
     * transaction, then every user is updated in one DML statement.
     */
    @AuraEnabled
    public static List<SalesforceUser> addUsers(List<UserMapping> mappings) {
        if (mappings == null || mappings.isEmpty()) {
            throw new SlackUsersException('Select a Salesforce user and a Slack user.');
        }

        Map<String, String> emailBySlackUserId = slackEmailByUserId();
        Map<Id, String> federationByUser = new Map<Id, String>();
        Set<String> federationKeys = new Set<String>();

        for (UserMapping mapping : mappings) {
            if (mapping == null || mapping.salesforceUserId == null || String.isBlank(mapping.slackUserId)) {
                throw new SlackUsersException('Each row needs a Salesforce user and a Slack user.');
            }
            if (mapping.salesforceUserId.getSobjectType() != User.SObjectType) {
                throw new SlackUsersException('salesforceUserId must be a User Id.');
            }
            if (federationByUser.containsKey(mapping.salesforceUserId)) {
                throw new SlackUsersException('Each Salesforce user can only be mapped once.');
            }

            String email = emailBySlackUserId.get(mapping.slackUserId.trim());
            if (String.isBlank(email)) {
                throw new SlackUsersException('The selected Slack user does not have an email.');
            }
            email = email.trim();
            if (email.length() > FEDERATION_ID_MAX_LENGTH) {
                throw new SlackUsersException(
                    'Federation Id must be ' + FEDERATION_ID_MAX_LENGTH + ' characters or fewer.'
                );
            }
            String federationKey = email.toLowerCase();
            if (federationKeys.contains(federationKey)) {
                throw new SlackUsersException('Each Slack email can only be assigned once.');
            }
            federationKeys.add(federationKey);
            federationByUser.put(mapping.salesforceUserId, email);
        }

        assertUsersExist(federationByUser.keySet());
        assertFederationIdsAvailable(federationByUser);

        List<User> updates = new List<User>();
        for (Id userId : federationByUser.keySet()) {
            updates.add(new User(Id = userId, FederationIdentifier = federationByUser.get(userId)));
        }
        for (Database.SaveResult result : Database.update(updates, false)) {
            if (!result.isSuccess()) {
                throw new SlackUsersException(result.getErrors()[0].getMessage());
            }
        }

        List<SalesforceUser> updated = new List<SalesforceUser>();
        for (User userRecord : [
            SELECT
                Id,
                Name,
                Username,
                Email,
                FederationIdentifier,
                IsActive,
                SmallPhotoUrl,
                Title,
                Profile.Name
            FROM User
            WHERE Id IN :federationByUser.keySet()
            ORDER BY Name
        ]) {
            updated.add(toSalesforceUser(userRecord));
        }
        return updated;
    }

    private static Map<String, String> slackEmailByUserId() {
        Map<String, String> emailBySlackUserId = new Map<String, String>();
        for (SlackOrgLinkController.SlackUser slackUser : SlackOrgLinkController.getAllSlackUsers()) {
            if (slackUser == null || String.isBlank(slackUser.slackUserId)) {
                continue;
            }
            emailBySlackUserId.put(slackUser.slackUserId, slackUser.email);
        }
        return emailBySlackUserId;
    }

    private static void assertUsersExist(Set<Id> userIds) {
        Set<Id> found = new Map<Id, User>([
            SELECT Id
            FROM User
            WHERE Id IN :userIds
        ]).keySet();
        if (found.size() != userIds.size()) {
            throw new SlackUsersException('User not found.');
        }
    }

    private static void assertFederationIdsAvailable(Map<Id, String> federationByUser) {
        Map<String, Id> intendedOwnerByEmail = new Map<String, Id>();
        for (Id userId : federationByUser.keySet()) {
            intendedOwnerByEmail.put(federationByUser.get(userId).toLowerCase(), userId);
        }

        for (User existing : [
            SELECT Id, FederationIdentifier
            FROM User
            WHERE FederationIdentifier IN :federationByUser.values()
        ]) {
            String currentValue = existing.FederationIdentifier == null
                ? ''
                : existing.FederationIdentifier.toLowerCase();
            Id intendedOwner = intendedOwnerByEmail.get(currentValue);
            if (intendedOwner == null || intendedOwner == existing.Id) {
                continue;
            }
            String replacement = federationByUser.get(existing.Id);
            if (replacement != null && replacement.toLowerCase() != currentValue) {
                continue;
            }
            throw new SlackUsersException('That Federation Id is already assigned to another user.');
        }
    }

    private static User loadUser(Id userId) {
        return [
            SELECT
                Id,
                Name,
                Username,
                Email,
                FederationIdentifier,
                IsActive,
                SmallPhotoUrl,
                Title,
                Profile.Name
            FROM User
            WHERE Id = :userId
            LIMIT 1
        ];
    }

    private static SalesforceUser toSalesforceUser(User userRecord) {
        SalesforceUser row = new SalesforceUser();
        row.id = userRecord.Id;
        row.name = userRecord.Name;
        row.username = userRecord.Username;
        row.email = userRecord.Email;
        row.federationIdentifier = userRecord.FederationIdentifier;
        row.isActive = userRecord.IsActive;
        row.photoUrl = userRecord.SmallPhotoUrl;
        row.title = userRecord.Title;
        row.profileName = userRecord.Profile == null ? null : userRecord.Profile.Name;
        return row;
    }
}
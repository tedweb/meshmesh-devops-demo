@IsTest
private class SlackUsersControllerTest {
    private static final String NEW_SLACK_EMAIL = 'slack.mission.control.add.users@example.com';
    private static final String TAKEN_SLACK_EMAIL = 'slack.mission.control.taken@example.com';

    private class SlackUsersMock implements HttpCalloutMock {
        private String body;

        SlackUsersMock(String body) {
            this.body = body;
        }

        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse();
            res.setStatusCode(200);
            res.setBody(body);
            return res;
        }
    }

    @TestSetup
    static void seedConflictingUser() {
        insert buildUser(TAKEN_SLACK_EMAIL);
    }

    @IsTest
    static void addUsers_setsFederationIdToSlackEmail() {
        stubSlackOrg(NEW_SLACK_EMAIL, 'U1');
        SlackUsersController.UserMapping mapping = new SlackUsersController.UserMapping();
        mapping.salesforceUserId = UserInfo.getUserId();
        mapping.slackUserId = 'U1';

        Test.startTest();
        List<SlackUsersController.SalesforceUser> updated = SlackUsersController.addUsers(
            new List<SlackUsersController.UserMapping>{ mapping }
        );
        Test.stopTest();

        Assert.areEqual(1, updated.size());
        Assert.areEqual(NEW_SLACK_EMAIL, updated[0].federationIdentifier);
        User stored = [
            SELECT FederationIdentifier
            FROM User
            WHERE Id = :UserInfo.getUserId()
        ];
        Assert.areEqual(NEW_SLACK_EMAIL, stored.FederationIdentifier);
    }

    @IsTest
    static void addUsers_rejectsSlackEmailAlreadyAssigned() {
        stubSlackOrg(TAKEN_SLACK_EMAIL, 'U2');
        SlackUsersController.UserMapping mapping = new SlackUsersController.UserMapping();
        mapping.salesforceUserId = UserInfo.getUserId();
        mapping.slackUserId = 'U2';

        Test.startTest();
        try {
            SlackUsersController.addUsers(new List<SlackUsersController.UserMapping>{ mapping });
            Assert.fail('Expected an existing Federation Id to be rejected.');
        } catch (SlackUsersController.SlackUsersException ex) {
            Assert.isTrue(ex.getMessage().contains('already assigned'), ex.getMessage());
        }
        Test.stopTest();
    }

    @IsTest
    static void addUsers_requiresASelection() {
        try {
            SlackUsersController.addUsers(new List<SlackUsersController.UserMapping>());
            Assert.fail('Expected an empty request to be rejected.');
        } catch (SlackUsersController.SlackUsersException ex) {
            Assert.areEqual('Select a Salesforce user and a Slack user.', ex.getMessage());
        }
    }

    private static void stubSlackOrg(String email, String slackUserId) {
        Slack__mdt details = new Slack__mdt();
        details.Org_UUID__c = 'org-uuid';
        SlackOrgLinkController.setMockDetails(details);
        Test.setMock(
            HttpCalloutMock.class,
            new SlackUsersMock(
                '[{"id":"' + slackUserId + '","username":"ada","email":"' + email + '","display_name":"Ada Lovelace"}]'
            )
        );
    }

    private static User buildUser(String federationId) {
        User runningUser = [
            SELECT ProfileId, TimeZoneSidKey, LocaleSidKey, EmailEncodingKey, LanguageLocaleKey
            FROM User
            WHERE Id = :UserInfo.getUserId()
        ];
        String uniqueKey = String.valueOf(Math.abs(Crypto.getRandomInteger()));
        return new User(
            Alias = 'slkusr',
            Email = 'slack.user.' + uniqueKey + '@example.com',
            EmailEncodingKey = runningUser.EmailEncodingKey,
            FederationIdentifier = federationId,
            LanguageLocaleKey = runningUser.LanguageLocaleKey,
            LastName = 'SlackUser',
            LocaleSidKey = runningUser.LocaleSidKey,
            ProfileId = runningUser.ProfileId,
            TimeZoneSidKey = runningUser.TimeZoneSidKey,
            Username = 'slack.user.' + uniqueKey + '@example.com'
        );
    }
}
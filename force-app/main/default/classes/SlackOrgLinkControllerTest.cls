@IsTest
private class SlackOrgLinkControllerTest {
    private class UsersMock implements HttpCalloutMock {
        private Integer statusCode;
        private String body;

        UsersMock(Integer statusCode, String body) {
            this.statusCode = statusCode;
            this.body = body;
        }

        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse();
            res.setStatusCode(statusCode);
            res.setBody(body);
            return res;
        }
    }

    @IsTest
    static void getAllSlackUsers_returnsEveryDemoZoneUser() {
        Slack__mdt details = new Slack__mdt();
        details.Org_UUID__c = 'org-uuid';
        SlackOrgLinkController.setMockDetails(details);
        Test.setMock(
            HttpCalloutMock.class,
            new UsersMock(
                200,
                '[' +
                    '{"id":"U2","username":"grace","email":"grace@example.com","is_primary_user":false},' +
                    '{"id":"U1","username":"ada","email":"ada@example.com","display_name":"Ada Lovelace","is_primary_user":true},' +
                    '{"username":""}' +
                ']'
            )
        );

        Test.startTest();
        List<SlackOrgLinkController.SlackUser> users = SlackOrgLinkController.getAllSlackUsers();
        Test.stopTest();

        Assert.areEqual(2, users.size(), 'Rows without an id or username should be skipped.');
        Assert.areEqual('Ada Lovelace', users[0].displayName);
        Assert.areEqual('U1', users[0].slackUserId);
        Assert.areEqual('ada@example.com', users[0].email);
        Assert.isTrue(users[0].isPrimaryUser);
        Assert.areEqual('grace', users[1].displayName);
        Assert.areEqual('U2', users[1].slackUserId);
    }

    @IsTest
    static void getAllSlackUsers_requiresConnectedOrg() {
        SlackOrgLinkController.setMockDetails(new Slack__mdt());

        try {
            SlackOrgLinkController.getAllSlackUsers();
            Assert.fail('Expected a missing Slack org to be rejected.');
        } catch (SlackOrgLinkController.SlackOrgLinkException ex) {
            Assert.isTrue(ex.getMessage().contains('No Slack Org details'), ex.getMessage());
        }
    }

    @IsTest
    static void getAllSlackUsers_reportsDemoZoneFailure() {
        Slack__mdt details = new Slack__mdt();
        details.Org_UUID__c = 'org-uuid';
        SlackOrgLinkController.setMockDetails(details);
        Test.setMock(HttpCalloutMock.class, new UsersMock(503, 'unavailable'));

        try {
            SlackOrgLinkController.getAllSlackUsers();
            Assert.fail('Expected a Demo Zone error to be rejected.');
        } catch (SlackOrgLinkController.SlackOrgLinkException ex) {
            Assert.isTrue(ex.getMessage().contains('503'), ex.getMessage());
        }
    }
}
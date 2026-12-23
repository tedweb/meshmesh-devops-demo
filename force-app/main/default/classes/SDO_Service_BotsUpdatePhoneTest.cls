/**
 * ST2-9: Unit tests for SDO_Service_BotsUpdatePhone (Einstein Bot invocable "Update Phone").
 * Covers single, bulk (200), invalid-input and empty-list scenarios.
 */
@IsTest
private class SDO_Service_BotsUpdatePhoneTest {

    @TestSetup
    static void makeData() {
        Account acct = new Account(Name = 'ST2-9 Test Account');
        insert acct;
        List<Contact> contacts = new List<Contact>();
        for (Integer i = 0; i < 200; i++) {
            contacts.add(new Contact(
                FirstName = 'Bot',
                LastName  = 'PhoneTest' + i,
                AccountId = acct.Id,
                Phone     = '(000) 000-0000'
            ));
        }
        insert contacts;
    }

    private static SDO_Service_BotsUpdatePhone.UpdateStringRequest req(Contact c, String value) {
        SDO_Service_BotsUpdatePhone.UpdateStringRequest r = new SDO_Service_BotsUpdatePhone.UpdateStringRequest();
        r.objContact = c;
        r.value = value;
        return r;
    }

    @IsTest
    static void updatesSingleContactPhone() {
        Contact c = [SELECT Id, Phone FROM Contact WHERE LastName = 'PhoneTest0' LIMIT 1];

        Test.startTest();
        List<Contact> result = SDO_Service_BotsUpdatePhone.updatePhone(
            new List<SDO_Service_BotsUpdatePhone.UpdateStringRequest>{ req(c, '(415) 555-0100') });
        Test.stopTest();

        System.assertEquals(1, result.size(), 'One result per request');
        System.assertEquals('(415) 555-0100', result[0].Phone, 'Returned contact carries new phone');
        System.assertEquals('(415) 555-0100', [SELECT Phone FROM Contact WHERE Id = :c.Id].Phone, 'Phone persisted');
    }

    @IsTest
    static void updatesAllContactsInBulkWithSingleDml() {
        List<Contact> contacts = [SELECT Id, LastName FROM Contact WHERE LastName LIKE 'PhoneTest%' ORDER BY LastName];
        List<SDO_Service_BotsUpdatePhone.UpdateStringRequest> requests = new List<SDO_Service_BotsUpdatePhone.UpdateStringRequest>();
        for (Integer i = 0; i < contacts.size(); i++) {
            requests.add(req(contacts[i], '555-' + String.valueOf(1000 + i)));
        }

        Test.startTest();
        List<Contact> result = SDO_Service_BotsUpdatePhone.updatePhone(requests);
        Integer dmlUsed = Limits.getDmlStatements();
        Test.stopTest();

        System.assertEquals(200, result.size(), 'One result per request, in order');
        System.assertEquals(1, dmlUsed, 'All contacts updated with a single DML statement');
        for (Integer i = 0; i < contacts.size(); i++) {
            System.assertEquals(contacts[i].Id, result[i].Id, 'Result order matches request order');
        }
        Integer updated = [SELECT COUNT() FROM Contact WHERE LastName LIKE 'PhoneTest%' AND Phone LIKE '555-%'];
        System.assertEquals(200, updated, 'Every contact in the bulk call was updated');
    }

    @IsTest
    static void skipsBlankValueAndNullContact() {
        Contact c = [SELECT Id, Phone FROM Contact WHERE LastName = 'PhoneTest1' LIMIT 1];
        Contact valid = [SELECT Id, Phone FROM Contact WHERE LastName = 'PhoneTest2' LIMIT 1];

        Test.startTest();
        List<Contact> result = SDO_Service_BotsUpdatePhone.updatePhone(
            new List<SDO_Service_BotsUpdatePhone.UpdateStringRequest>{
                req(c, '   '),
                req(null, '(415) 555-0199'),
                req(valid, '(415) 555-0123')
            });
        Test.stopTest();

        System.assertEquals(3, result.size(), 'One result per request');
        System.assertEquals('(000) 000-0000', [SELECT Phone FROM Contact WHERE Id = :c.Id].Phone, 'Blank value leaves phone unchanged');
        System.assertEquals(null, result[1], 'Null contact is returned as null');
        System.assertEquals('(415) 555-0123', [SELECT Phone FROM Contact WHERE Id = :valid.Id].Phone, 'Valid request after invalid ones is still processed');
    }

    @IsTest
    static void emptyRequestListReturnsEmptyList() {
        Test.startTest();
        List<Contact> result = SDO_Service_BotsUpdatePhone.updatePhone(
            new List<SDO_Service_BotsUpdatePhone.UpdateStringRequest>());
        Test.stopTest();

        System.assertNotEquals(null, result, 'Never returns null');
        System.assertEquals(0, result.size(), 'Empty input returns empty output');
    }
}

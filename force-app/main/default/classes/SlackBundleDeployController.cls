/**
 * Demo Zone callouts for Slack demo bundles.
 */
public with sharing class SlackBundleDeployController {
    // ========================================================================
    // CONSTANTS & WRAPPER CLASSES & LOAD INITIAL DATA
    // ========================================================================

    private static final String BUNDLES_PATH = 'callout:DemoZone/admin/api/demo-bundles';
    private static final String EXTERNAL_IDS_PATH = 'callout:DemoZone/admin/api/demo-bundles/{0}/external-ids';
    private static final String ENABLE_PATH = 'callout:DemoZone/admin/api/demo-bundles/{0}/enable?org_id={1}&salesforce_fid={2}';
    private static final String RECORD_CHANNEL_OBJECT_TYPES_PATH =
        'callout:DemoZone/admin/api/orgs/{0}/record-channel-object-types?salesforce_org_id={1}';
    private static final String SUBSCRIBED_BUNDLES_PATH =
        'callout:DemoZone/admin/api/demo-bundles/{0}/subscriptions';

    public class SlackBundleDeployException extends Exception {
    }

    private class RecordMapping {
        String objectApiName;
        String externalId;
        Id recordId;
    }

    public class ChannelRegistration {
        @AuraEnabled
        public String recordId { get; set; }
        @AuraEnabled
        public String externalId { get; set; }
    }

    public class RecordSearchResult {
        @AuraEnabled
        public String recordId { get; set; }
        @AuraEnabled
        public String recordName { get; set; }
        @AuraEnabled
        public String objectApiName { get; set; }
        @AuraEnabled
        public String objectLabel { get; set; }
    }

    private class SearchTarget {
        String objectApiName;
        String objectLabel;
        String nameField;
    }

    private static final Pattern SAFE_IDENTIFIER = Pattern.compile('^[A-Za-z][A-Za-z0-9_]*$');
    private static final Integer SEARCH_OBJECTS_PER_QUERY = 20;
    private static final Integer SEARCH_RESULT_LIMIT = 25;

    private static Slack__mdt loadSlackDetails() {
        List<Slack__mdt> rows = [
            SELECT Org_UUID__c, Owner_Email__c
            FROM Slack__mdt
            LIMIT 1
        ];

        return rows.isEmpty() ? null : rows[0];
    }

    private static Boolean runChannelFlow(Id recordId) {
        try {
            Map<String, Object> inputs = new Map<String, Object>{
                'recordId' => recordId
            };
            Flow.Interview.Create_Record_Channel interview = new Flow.Interview.Create_Record_Channel(
                inputs
            );
            interview.start();
            return interview.getVariableValue('slack_channel_id') != null;
        } catch (Exception e) {
            System.debug(
                LoggingLevel.ERROR,
                'Flow Error: Create_Record_Channel failed for ' +
                    recordId +
                    ': ' +
                    e.getMessage()
            );
            return false;
        }
    }

    private static void registerExternalIds(
        String demoZoneBundleKey,
        String slackOrgId,
        String salesforceOrgId,
        List<RecordMapping> mappings
    ) {
        List<Map<String, Object>> body = new List<Map<String, Object>>();
        for (RecordMapping rm : mappings) {
            body.add(
                new Map<String, Object>{
                    'salesforce_org_id' => salesforceOrgId,
                    'record_id' => rm.recordId,
                    'external_id' => rm.externalId
                }
            );
        }

        HttpRequest req = new HttpRequest();
        req.setEndpoint(
            String.format(
                EXTERNAL_IDS_PATH,
                new List<String>{ EncodingUtil.urlEncode(slackOrgId, 'UTF-8') }
            )
        );
        req.setMethod('POST');
        req.setHeader('Content-Type', 'application/json');
        req.setHeader('Accept', 'application/json');
        req.setTimeout(20000);
        req.setBody(JSON.serialize(body));

        HttpResponse res = new Http().send(req);
        if (res.getStatusCode() != 200 && res.getStatusCode() != 201) {
            throw new SlackBundleDeployException(
                'Demo Zone returned ' +
                    res.getStatusCode() +
                    ' registering external ids for bundle ' +
                    demoZoneBundleKey +
                    ': ' +
                    truncatedBody(res)
            );
        }
    }

    private static void enableBundle(
        String demoZoneBundleKey,
        String slackOrgId,
        String salesforceFid
    ) {
        HttpRequest req = new HttpRequest();
        req.setEndpoint(
            String.format(
                ENABLE_PATH,
                new List<String>{
                    EncodingUtil.urlEncode(demoZoneBundleKey, 'UTF-8'),
                    EncodingUtil.urlEncode(slackOrgId, 'UTF-8'),
                    EncodingUtil.urlEncode(salesforceFid.toLowerCase(), 'UTF-8')
                }
            )
        );
        req.setMethod('POST');
        req.setHeader('Content-Type', 'application/json');
        req.setHeader('Accept', 'application/json');
        req.setTimeout(20000);

        HttpResponse res = new Http().send(req);
        if (res.getStatusCode() != 200 && res.getStatusCode() != 201) {
            throw new SlackBundleDeployException(
                'Demo Zone returned ' +
                    res.getStatusCode() +
                    ' enabling bundle ' +
                    demoZoneBundleKey +
                    ': ' +
                    truncatedBody(res)
            );
        }
    }

    private static String truncatedBody(HttpResponse res) {
        String responseBody = res.getBody();
        if (String.isBlank(responseBody)) {
            return '(empty response body)';
        }
        return responseBody.length() > 500
            ? responseBody.substring(0, 500)
            : responseBody;
    }

    private static String currentSalesforceOrgId() {
        return to18CharId(
            String.valueOf(UserInfo.getOrganizationId()),
            'salesforceOrgId'
        );
    }

    private static String to18CharId(String inputId, String fieldLabel) {
        if (String.isBlank(inputId)) {
            throw new SlackBundleDeployException(fieldLabel + ' is required.');
        }
        try {
            return String.valueOf(Id.valueOf(inputId.trim()));
        } catch (Exception e) {
            throw new SlackBundleDeployException(
                fieldLabel + ' must be a valid Salesforce Id: ' + inputId
            );
        }
    }

    private static Slack__mdt requireSlackDetails() {
        Slack__mdt slackDetails = loadSlackDetails();

        if (
            slackDetails == null ||
            String.isBlank(slackDetails.Org_UUID__c) ||
            String.isBlank(slackDetails.Owner_Email__c)
        ) {
            throw new SlackBundleDeployException(
                'No Slack Org details found in Slack__mdt. Make sure to run the brix Slack Connect.'
            );
        }
        return slackDetails;
    }

    private static String requireSlackOrgUuid() {
        Slack__mdt slackDetails = loadSlackDetails();
        if (slackDetails == null || String.isBlank(slackDetails.Org_UUID__c)) {
            throw new SlackBundleDeployException(
                'No Slack Org UUID found in Slack__mdt. Make sure to run the brix Slack Connect.'
            );
        }
        return slackDetails.Org_UUID__c;
    }

    @AuraEnabled(cacheable=true)
    public static String getDemoBundles() {
        HttpRequest req = new HttpRequest();
        req.setEndpoint(BUNDLES_PATH);
        req.setMethod('GET');
        req.setHeader('Content-Type', 'application/json');
        req.setHeader('Accept', 'application/json');
        req.setTimeout(20000);

        HttpResponse res = new Http().send(req);
        if (res.getStatusCode() != 200 && res.getStatusCode() != 201) {
            throw new SlackBundleDeployException(
                'Demo Zone returned ' +
                    res.getStatusCode() +
                    ' getting demo bundles: ' +
                    truncatedBody(res)
            );
        }

        return res.getBody();
    }

    @AuraEnabled
    public static List<String> createRecordChannels(List<String> recordIds) {
        requireSlackDetails();
        if (recordIds == null || recordIds.isEmpty()) {
            throw new SlackBundleDeployException('At least one record is required.');
        }

        List<String> readyRecordIds = new List<String>();
        for (String rawId : recordIds) {
            Id recordId = (Id) to18CharId(rawId, 'recordId');
            if (runChannelFlow(recordId)) {
                readyRecordIds.add(String.valueOf(recordId));
            }
        }
        return readyRecordIds;
    }

    @AuraEnabled
    public static Boolean registerAndEnableDemoBundle(
        String demoZoneBundleKey,
        List<ChannelRegistration> channels
    ) {
        if (String.isBlank(demoZoneBundleKey)) {
            throw new SlackBundleDeployException('demoZoneBundleKey is required.');
        }

        Slack__mdt slackDetails = requireSlackDetails();
        List<RecordMapping> mappings = new List<RecordMapping>();
        if (channels != null) {
            for (ChannelRegistration channel : channels) {
                if (
                    channel == null ||
                    String.isBlank(channel.recordId) ||
                    String.isBlank(channel.externalId)
                ) {
                    continue;
                }
                RecordMapping mapping = new RecordMapping();
                mapping.recordId = to18CharId(channel.recordId, 'recordId');
                mapping.externalId = channel.externalId.trim();
                mappings.add(mapping);
            }
        }
        if (mappings.isEmpty()) {
            throw new SlackBundleDeployException(
                'No record channels are ready to register.'
            );
        }

        String salesforceOrgId = currentSalesforceOrgId();
        registerExternalIds(
            demoZoneBundleKey,
            slackDetails.Org_UUID__c,
            salesforceOrgId,
            mappings
        );
        enableBundle(
            demoZoneBundleKey,
            slackDetails.Org_UUID__c,
            slackDetails.Owner_Email__c
        );
        return true;
    }








    // ========================================================================
    // Used METHODS
    // ========================================================================
    @AuraEnabled
    public static Boolean enableDemoBundle(String demoZoneBundleKey) {
        if (String.isBlank(demoZoneBundleKey)) {
            throw new SlackBundleDeployException('demoZoneBundleKey is required.');
        }

        Slack__mdt slackDetails = requireSlackDetails();
        enableBundle(
            demoZoneBundleKey,
            slackDetails.Org_UUID__c,
            slackDetails.Owner_Email__c
        );
        return true;
    }

    @AuraEnabled(cacheable=true)
    public static String getRecordChannelObjectTypes(String salesforceOrgId) {
        String slackOrgUuid = requireSlackOrgUuid();
        String resolvedSalesforceOrgId = String.isBlank(salesforceOrgId)
            ? currentSalesforceOrgId()
            : to18CharId(salesforceOrgId, 'salesforceOrgId');

        HttpRequest req = new HttpRequest();
        req.setEndpoint(
            String.format(
                RECORD_CHANNEL_OBJECT_TYPES_PATH,
                new List<String>{
                    EncodingUtil.urlEncode(slackOrgUuid, 'UTF-8'),
                    EncodingUtil.urlEncode(resolvedSalesforceOrgId, 'UTF-8')
                }
            )
        );
        req.setMethod('GET');
        req.setHeader('Content-Type', 'application/json');
        req.setHeader('Accept', 'application/json');
        req.setTimeout(20000);

        HttpResponse res = new Http().send(req);
        if (res.getStatusCode() != 200 && res.getStatusCode() != 201) {
            throw new SlackBundleDeployException(
                'Demo Zone returned ' +
                    res.getStatusCode() +
                    ' getting record channel object types: ' +
                    truncatedBody(res)
            );
        }

        return res.getBody();
    }

    /**
     * Searches records across the object types enabled for record channels.
     * Each SOSL query covers up to 20 objects, using that object's name field.
     */
    @AuraEnabled
    public static List<RecordSearchResult> searchRecordChannelRecords(
        String searchTerm,
        List<String> objectApiNames
    ) {
        String term = sanitizeSearchTerm(searchTerm);
        if (String.isBlank(term) || term.length() < 2) {
            return new List<RecordSearchResult>();
        }

        List<RecordSearchResult> results = new List<RecordSearchResult>();
        for (List<SearchTarget> chunk : chunkTargets(searchableTargets(objectApiNames))) {
            results.addAll(searchChunk(term, chunk));
            if (results.size() >= SEARCH_RESULT_LIMIT) {
                break;
            }
        }
        return trimResults(results);
    }

    private static List<RecordSearchResult> searchChunk(String term, List<SearchTarget> chunk) {
        try {
            return runSearch(term, chunk);
        } catch (Exception firstAttempt) {
            if (chunk.size() == 1) {
                return new List<RecordSearchResult>();
            }
            List<RecordSearchResult> results = new List<RecordSearchResult>();
            for (SearchTarget target : chunk) {
                results.addAll(searchChunk(term, new List<SearchTarget>{ target }));
            }
            return results;
        }
    }

    private static List<RecordSearchResult> runSearch(String term, List<SearchTarget> chunk) {
        List<String> returningClauses = new List<String>();
        for (SearchTarget target : chunk) {
            returningClauses.add(
                target.objectApiName + '(Id, ' + target.nameField + ' LIMIT 5)'
            );
        }
        String sosl =
            'FIND {' +
            term +
            '} IN NAME FIELDS RETURNING ' +
            String.join(returningClauses, ', ');
        List<List<SObject>> groups = Search.query(sosl);

        List<RecordSearchResult> results = new List<RecordSearchResult>();
        for (Integer index = 0; index < groups.size() && index < chunk.size(); index++) {
            SearchTarget target = chunk[index];
            for (SObject record : groups[index]) {
                RecordSearchResult result = new RecordSearchResult();
                result.recordId = String.valueOf(record.Id);
                Object nameValue = record.get(target.nameField);
                result.recordName = nameValue == null
                    ? result.recordId
                    : String.valueOf(nameValue);
                result.objectApiName = target.objectApiName;
                result.objectLabel = target.objectLabel;
                results.add(result);
            }
        }
        return results;
    }

    private static List<SearchTarget> searchableTargets(List<String> objectApiNames) {
        List<SearchTarget> targets = new List<SearchTarget>();
        if (objectApiNames == null) {
            return targets;
        }

        Map<String, Schema.SObjectType> describedObjects = Schema.getGlobalDescribe();
        Set<String> seenNames = new Set<String>();
        for (String rawName : objectApiNames) {
            if (String.isBlank(rawName)) {
                continue;
            }
            String requestedName = rawName.trim();
            if (
                !seenNames.add(requestedName.toLowerCase()) ||
                !SAFE_IDENTIFIER.matcher(requestedName).matches()
            ) {
                continue;
            }
            Schema.SObjectType objectType = describedObjects.get(requestedName);
            if (objectType == null) {
                continue;
            }
            Schema.DescribeSObjectResult objectDescribe = objectType.getDescribe();
            if (!objectDescribe.isSearchable() || !objectDescribe.isAccessible()) {
                continue;
            }
            String nameField = nameFieldApiName(objectDescribe);
            if (nameField == null) {
                continue;
            }
            SearchTarget target = new SearchTarget();
            target.objectApiName = objectDescribe.getName();
            target.objectLabel = objectDescribe.getLabel();
            target.nameField = nameField;
            targets.add(target);
        }
        return targets;
    }

    private static String nameFieldApiName(Schema.DescribeSObjectResult objectDescribe) {
        for (Schema.SObjectField field : objectDescribe.fields.getMap().values()) {
            Schema.DescribeFieldResult fieldDescribe = field.getDescribe();
            if (!fieldDescribe.isNameField() || !fieldDescribe.isAccessible()) {
                continue;
            }
            String apiName = fieldDescribe.getName();
            if (SAFE_IDENTIFIER.matcher(apiName).matches()) {
                return apiName;
            }
        }
        return null;
    }

    private static List<List<SearchTarget>> chunkTargets(List<SearchTarget> targets) {
        List<List<SearchTarget>> chunks = new List<List<SearchTarget>>();
        List<SearchTarget> current = new List<SearchTarget>();
        for (SearchTarget target : targets) {
            current.add(target);
            if (current.size() == SEARCH_OBJECTS_PER_QUERY) {
                chunks.add(current);
                current = new List<SearchTarget>();
            }
        }
        if (!current.isEmpty()) {
            chunks.add(current);
        }
        return chunks;
    }

    private static List<RecordSearchResult> trimResults(List<RecordSearchResult> results) {
        if (results.size() <= SEARCH_RESULT_LIMIT) {
            return results;
        }
        List<RecordSearchResult> trimmed = new List<RecordSearchResult>();
        for (Integer index = 0; index < SEARCH_RESULT_LIMIT; index++) {
            trimmed.add(results[index]);
        }
        return trimmed;
    }

    private static String sanitizeSearchTerm(String searchTerm) {
        if (String.isBlank(searchTerm)) {
            return '';
        }
        return searchTerm.replaceAll('[^A-Za-z0-9 .@_-]', ' ').replaceAll('\\s+', ' ').trim();
    }

    @AuraEnabled(cacheable=true)
    public static String getSubscribedBundles() {
        String resolvedSlackOrgUuid = requireSlackOrgUuid();

        HttpRequest req = new HttpRequest();
        req.setEndpoint(
            String.format(
                SUBSCRIBED_BUNDLES_PATH,
                new List<String>{ EncodingUtil.urlEncode(resolvedSlackOrgUuid, 'UTF-8') }
            )
        );
        req.setMethod('GET');
        req.setHeader('Content-Type', 'application/json');
        req.setHeader('Accept', 'application/json');
        req.setTimeout(20000);

        HttpResponse res = new Http().send(req);
        
        if (res.getStatusCode() != 200 && res.getStatusCode() != 201) {
            throw new SlackBundleDeployException(
                'Demo Zone returned ' +
                    res.getStatusCode() +
                    ' getting subscribed bundles: ' +
                    truncatedBody(res)
            );
        }

        return res.getBody();
    }
}
/**
 * Loads Agentforce agents for the Slack org linked to this Salesforce org.
 * Calls Demo Zone through the DemoZone Named Credential:
 * callout:DemoZone/admin/api/external/org/{orgUuid}/agents
 * The org id is Slack__mdt.Org_UUID__c, the same value used by the users callout.
 */
public with sharing class SlackAgentforceAgentsController {
    private static final String AGENTS_PATH =
        'callout:DemoZone/admin/api/external/org/{0}/agents';
    private static final String ACTIVATE_PATH =
        'callout:DemoZone/admin/api/external/org/{0}/agents/activate';

    private static final String DETAILS_MISSING_MESSAGE =
        'No Slack Org UUID found in Slack__mdt. Make sure to run the brix Slack Connect.';

    public class SlackAgentforceAgentsException extends Exception {
    }

    /**
     * Returns Demo Zone agents for the connected Slack org, limited to agents
     * whose org_id matches the Salesforce org running this request.
     */
    @AuraEnabled(cacheable=true)
    public static String getAgents() {
        String slackOrgUuid = requireSlackOrgUuid();

        HttpRequest request = new HttpRequest();
        request.setEndpoint(
            String.format(
                AGENTS_PATH,
                new List<String>{ EncodingUtil.urlEncode(slackOrgUuid, 'UTF-8') }
            )
        );
        request.setMethod('GET');
        request.setHeader('Content-Type', 'application/json');
        request.setHeader('Accept', 'application/json');
        request.setTimeout(20000);

        HttpResponse response = new Http().send(request);
        Integer statusCode = response.getStatusCode();
        if (statusCode != 200 && statusCode != 201) {
            throw new SlackAgentforceAgentsException(
                'Demo Zone returned ' +
                    statusCode +
                    ' getting agents: ' +
                    truncatedBody(response)
            );
        }

        return filterAgentsForCurrentOrg(response.getBody());
    }

    private static String filterAgentsForCurrentOrg(String responseBody) {
        if (String.isBlank(responseBody)) {
            return responseBody;
        }

        Object parsed = JSON.deserializeUntyped(responseBody);
        String currentOrgId = UserInfo.getOrganizationId();
        return JSON.serialize(filterAgentNode(parsed, currentOrgId));
    }

    private static Object filterAgentNode(Object node, String currentOrgId) {
        if (node instanceof List<Object>) {
            List<Object> kept = new List<Object>();
            for (Object item : (List<Object>) node) {
                if (!(item instanceof Map<String, Object>)) {
                    continue;
                }
                if (belongsToCurrentOrg((Map<String, Object>) item, currentOrgId)) {
                    kept.add(item);
                }
            }
            return kept;
        }

        if (node instanceof Map<String, Object>) {
            Map<String, Object> payload = (Map<String, Object>) node;
            for (String key : payload.keySet()) {
                Object value = payload.get(key);
                if (value instanceof List<Object>) {
                    payload.put(key, filterAgentNode(value, currentOrgId));
                }
            }
            return payload;
        }

        return node;
    }

    private static Boolean belongsToCurrentOrg(
        Map<String, Object> agent,
        String currentOrgId
    ) {
        Object orgId = agent.get('org_id');
        if (orgId == null && agent.get('agent') instanceof Map<String, Object>) {
            orgId = ((Map<String, Object>) agent.get('agent')).get('org_id');
        }
        if (orgId == null) {
            return false;
        }
        return sameSalesforceOrg(String.valueOf(orgId), currentOrgId);
    }

    private static Boolean sameSalesforceOrg(String left, String right) {
        if (String.isBlank(left) || String.isBlank(right)) {
            return false;
        }
        try {
            return Id.valueOf(left.trim()) == Id.valueOf(right.trim());
        } catch (Exception ignored) {
            return left.trim().equalsIgnoreCase(right.trim());
        }
    }

    /**
     * Asks Demo Zone to activate one requested agent for the connected Slack org.
     * POST callout:DemoZone/admin/api/external/org/{orgUuid}/agents/activate
     * Body: { "agent_name": "<agent name>" }
     * The org segment is Slack__mdt.Org_UUID__c, the same id used to list agents.
     */
    @AuraEnabled
    public static void activateAgent(String agentName) {
        if (String.isBlank(agentName)) {
            throw new SlackAgentforceAgentsException('agentName is required.');
        }

        String slackOrgUuid = requireSlackOrgUuid();
        HttpRequest request = new HttpRequest();
        request.setEndpoint(
            String.format(
                ACTIVATE_PATH,
                new List<String>{ EncodingUtil.urlEncode(slackOrgUuid, 'UTF-8') }
            )
        );
        request.setMethod('POST');
        request.setHeader('Content-Type', 'application/json');
        request.setHeader('Accept', 'application/json');
        request.setTimeout(20000);
        request.setBody(
            JSON.serialize(new Map<String, String>{ 'agent_name' => agentName.trim() })
        );

        HttpResponse response = new Http().send(request);
        Integer statusCode = response.getStatusCode();
        if (statusCode != 200 && statusCode != 201 && statusCode != 202 && statusCode != 204) {
            throw new SlackAgentforceAgentsException(
                'Demo Zone returned ' +
                    statusCode +
                    ' activating agent: ' +
                    truncatedBody(response)
            );
        }
    }

    private static String requireSlackOrgUuid() {
        List<Slack__mdt> rows = [
            SELECT Org_UUID__c
            FROM Slack__mdt
            LIMIT 1
        ];
        if (rows.isEmpty() || String.isBlank(rows[0].Org_UUID__c)) {
            throw new SlackAgentforceAgentsException(DETAILS_MISSING_MESSAGE);
        }
        return rows[0].Org_UUID__c;
    }

    private static String truncatedBody(HttpResponse response) {
        String responseBody = response.getBody();
        if (String.isBlank(responseBody)) {
            return '(empty response body)';
        }
        return responseBody.length() > 500
            ? responseBody.substring(0, 500)
            : responseBody;
    }
}
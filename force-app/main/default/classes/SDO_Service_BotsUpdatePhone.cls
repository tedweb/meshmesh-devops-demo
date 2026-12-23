/**
 * Einstein Bot invocable: updates the Phone on the Contact supplied with each request.
 *
 * ST2-9 (MeshCheck): bulkified. All valid requests are now updated in a single DML statement,
 * one result is returned per request (in order), invalid requests are passed through unchanged,
 * and an empty request list returns an empty list. Raised to API 66.0.
 * The invocable label and signature are unchanged, so existing bots keep working.
 */
global class SDO_Service_BotsUpdatePhone
{
    @InvocableMethod(label='Einstein Chatbots - Update Phone' description='Allows the user to change the Phone number for their Community User and Contact')
    global static List<Contact> updatePhone(List<UpdateStringRequest> requests)
    {
        List<Contact> results = new List<Contact>();
        if (requests == null || requests.isEmpty())
        {
            return results;
        }

        Map<Id, Contact> contactsToUpdate = new Map<Id, Contact>();
        for (UpdateStringRequest request : requests)
        {
            Contact currentContact = (request == null) ? null : request.objContact;
            if (currentContact != null && currentContact.Id != null && String.isNotBlank(request.value))
            {
                currentContact.Phone = request.value.trim();
                contactsToUpdate.put(currentContact.Id, currentContact);
            }
            results.add(currentContact);
        }

        if (!contactsToUpdate.isEmpty())
        {
            update contactsToUpdate.values();
        }
        return results;
    }

    global class UpdateStringRequest
    {
        @InvocableVariable(required=true)
        global string value;
        @InvocableVariable(required=true)
        global Contact objContact;
    }
}

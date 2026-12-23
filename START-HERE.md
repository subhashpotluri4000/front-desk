# Front Desk: start here

Everything runs on your own PC and costs nothing. Do the parts in order. Stop wherever you like; nothing breaks.
If a screen looks different from a step, stop and ask Claude. Never paste a password, key or certificate into chat.

## Part 1. Install Docker Desktop (the free app that runs n8n)
1. Open https://docs.docker.com/desktop/setup/install/windows-install/ and press the Windows download button (choose x86_64 if asked).
2. Double-click `Docker Desktop Installer.exe`. Keep the default choices, with "Use WSL 2 instead of Hyper-V" ticked.
3. Press Close when it finishes. Restart the PC if it asks.
4. Open Docker Desktop from the Start menu and accept the agreement. You can skip signing in.
5. Wait until it says the engine is running.

## Part 2. Start n8n
1. In `E:\FrontDesk`, double-click `1-start.bat`. The first time takes a few minutes.
2. Open http://localhost:5678 and make your n8n owner account. It lives only on this PC. Choose a new password and save it in your password manager.
3. Double-click `2-first-setup.bat`. It should end with "Setup finished."
4. Refresh n8n. You should see three workflows starting with "Front Desk".

## Part 3. Connect the database
1. Double-click `database-password.html` and keep that page open.
2. In Supabase, open the **knowledge-assistant** project, then **SQL Editor**. Paste the first box and press **Run**.
3. In Supabase, open **Database settings**, find **SSL Configuration** and download the certificate (a small public file that proves the database is the real one).
4. In Supabase, press **Connect** at the top and choose **Session pooler**. Keep it open; you need the **host** from it.
5. In n8n, open **Credentials**, then **Front Desk database**, and fill in:
   - Host: the host from step 4 (it ends in `pooler.supabase.com`)
   - Database: `postgres`
   - User: `frontdesk_n8n.YOUR_PROJECT_REF`
   - Password: the second box from step 1
   - Port: `5432`
   - SSL: **Require**
   - CA certificate: open the file from step 3 in Notepad, copy everything, paste it here
   - Leave "Ignore SSL Issues" switched **off**
6. Press **Save**. It should say the connection worked.
7. Try it: open http://localhost:8080 and send a made-up question. In Supabase, **Table Editor**, choose the schema **frontdesk**, table **messages**. Your question should be there.
   The log will also say `sheet_failed`. That is expected until Part 4.

## Part 4. Connect the demo Gmail and the Google Sheet
Use the empty demo Gmail account for all of this, never your personal one.
1. Sign in to the demo Gmail, open https://sheets.new, and name the file `Clinic CRM`.
2. Choose **File > Import > Upload**, pick `crm-sheet-headers.csv`, and choose **Replace spreadsheet**. Rename the tab at the bottom to `Enquiries`.
3. Open https://console.cloud.google.com with the same account and create a project called `Front Desk`. You do not need to add a card or start a paid trial.
4. Search for and **Enable** these three, one at a time: **Gmail API**, **Google Sheets API**, **Google Drive API**.
5. Open **Google Auth Platform** and press **Get started**. App name `Front Desk`, your demo email, audience **External**. Finish.
6. Under **Audience**, add the demo Gmail address as a **test user**. Leave the app in **Testing**.
7. Under **Clients**, create a client of type **Web application**. Under "Authorized redirect URIs" add exactly:
   `http://localhost:5678/rest/oauth2-credential/callback`
8. Google shows a **Client ID** and **Client secret**. In n8n, **Credentials**, open **Clinic demo Gmail**, paste both, press **Sign in with Google** and choose the demo account. Google warns that the app is not verified; that is your own app, so continue.
9. Do the same with the same ID and secret in **Clinic CRM Sheet**.
10. In n8n, open **Front Desk 3 - CRM sheet**, double-click **Write the row**, set Document to **From list**, choose `Clinic CRM`, and check the sheet is `Enquiries`. Go back and press **Publish**.
11. Open **Front Desk 2 - Gmail in** and press **Publish**.
12. Send an email to the demo inbox from another account. Within about a minute it should appear in the sheet.

While the Google app is in Testing, Google ends the sign-in after 7 days. When that happens, open the two Google credentials and sign in again.

## Part 5. Phase 2: the AI step (sort, pull out details, draft a reply)
Nothing is ever sent to a customer in this phase. The AI only reads, sorts and drafts. Drafts wait for the owner (Phase 3).
1. Get a free Gemini key: sign in to the demo Gmail, open https://aistudio.google.com/apikey, press **Create API key**, copy it. Never paste it in chat or in any file.
2. Double-click `4-add-phase2.bat` in this folder. It adds the new workflow, then restarts n8n. Wait 30 seconds.
3. In n8n, open **Credentials**, then **Gemini key**. Leave **Name** as `x-goog-api-key`. Paste the key into **Value**. Press **Save**.
4. Send a fake enquiry on http://localhost:8080, for example `Do you do cleanings, and what does it cost?`
5. In Supabase, **Table Editor**, schema **frontdesk**, table **analyses**. A row should appear within a few seconds, with a category, a confidence and a draft reply (status `pending_approval`).
The free Gemini plan may use what you send to improve Google products, so only ever use fake data. A real client needs a paid plan or another model.
If the AI is down or out of free limit, the message is still saved and shows up in `analyses` as `fallback` with `needs_person = true`. Nothing is lost.

## Every day
- Start: open Docker Desktop, then `1-start.bat`. Stop: `stop.bat`.
- After changing a workflow: `3-save-workflows-to-folder.bat` saves a clean copy in `n8n\workflows`.
- Never run `docker compose down -v`. The `-v` deletes your n8n account and saved logins.

## Part 6. Backup AI model and one CRM row per person
1. Make sure Docker Desktop says **Engine running**.
2. Double-click `5-update.bat`. It adds both changes, saves the workflows into `n8n/workflows`, and restarts n8n.
3. Wait 30 seconds, then open http://localhost:5678.

Your sheet choice stays as it was. Old duplicate rows already in the sheet are not removed; delete them by hand if you like.

## Part 7. Phase 3: the approval inbox
1. Make sure Docker Desktop says **Engine running**.
2. Double-click `6-add-inbox.bat`. Wait for "Done", then 30 seconds.
3. Open http://localhost:5678, then **Credentials**, then **Inbox passcode**. Leave **Name** as `x-frontdesk-passcode`.
   In **Value** type a passcode of your own, 12 characters or more, and click **Save**. Do not share it or paste it in chat.
4. Open http://localhost:8080/inbox/ and type the same passcode.

**Approve and send sends a real email** from the demo Gmail. To see one arrive, test with the demo Gmail's own
address as the customer. Addresses ending in example.com do not exist, so those replies bounce back.
The inbox is locked for everyone until you set the passcode.

## Part 8. "Replied" in the CRM sheet
Double-click `7-mark-replied.bat`, wait for "Done", then 30 seconds.
After you approve a reply, that person's row changes to **Replied**, unless they have another message still waiting.
A status you typed yourself (such as "Booked") is left as it is.

## Part 9. Ignore our own replies
Double-click `8-ignore-own-replies.bat`, wait for "Done", then 30 seconds.
If you test with the demo Gmail writing to itself, the reply that comes back is no longer treated as a new message.

## Part 10. Booking check
First do the calendar setup: a calendar named `Clinic bookings` in the demo Gmail, and the `Clinic calendar` sign-in in n8n (`9-add-calendar.bat`).
Then double-click `10-add-booking.bat`. In the inbox, a booking message shows the free times. Pick one and press **Book**, check the reply, then **Approve and send**.
Slots are 30 minutes, one dentist, Monday to Saturday, 9:30 am to 6:00 pm. To cancel a booking, delete it in Google Calendar.

## Part 11: Daily summary
1. Make sure Docker Desktop says Engine running.
2. Double-click `11-add-daily-summary.bat` and wait 30 seconds.
3. To send one now: open http://localhost:5678, open "Front Desk 6 - Daily summary", press "Execute workflow".

It emails the demo Gmail at 8 pm every day. Your PC must be on with Docker running at that time; a missed summary is not sent later.

## Part 12: Follow-ups, retries and invoices
1. Make sure Docker Desktop says Engine running.
2. Double-click `12-finish-phase3.bat`, wait for "Done", then 30 seconds.
3. Open http://localhost:8080/inbox/ and press Ctrl+F5 (reload without the old copy).
4. From your own email (not the demo Gmail), send `test-invoices/invoice-1-normal.pdf` to the demo Gmail with the subject "Invoice". Wait 2 minutes.
   The inbox shows the invoice details, and your sheet gets an **Invoices** tab.
5. Then send `test-invoices/invoice-2-changed-bank.pdf` from the same address. The inbox should warn that the bank account changed.

What it does:
- **Follow-ups:** if someone does not answer for 2 days after our reply, a short draft appears in the inbox. Nothing is sent until you approve it.
- **Retries:** a failed AI, sheet or invoice step is tried 3 more times. After that it is listed under "Still failing".
- **Invoices:** only PDF files up to 5 MB. Nothing is ever paid from here. Always check the amount against the PDF.

The test invoices are made up. Use only fake data: Google's free AI tier may use what you send.

## Part 13: Test scores and the monitoring page
1. Make sure Docker Desktop says Engine running.
2. Double-click `13-add-monitoring.bat`, wait for "Done", then 30 seconds.
3. Open http://localhost:5678, open **Front Desk 9 - Run the tests**, press **Execute workflow**. Keep the PC on for about 6 minutes.
4. Open http://localhost:8080/monitor/ and type the same passcode as the inbox.

- The 40 test messages are made up and never touch your customer list, your sheet or your email.
- One run uses about 40 to 50 free AI calls. Do not run it again and again in one day.
- The score is checked by plain code, not by another AI. It does not judge how friendly a reply sounds.
- If you change the AI's instructions or model in workflow 4, run `13-add-monitoring.bat` again, then run the tests and compare.

## Part 14: Reply on WhatsApp

**First, install**
1. Make sure Docker Desktop says Engine running.
2. Double-click `14-add-whatsapp.bat`, wait for "Done", then 30 seconds.

**Then give n8n a WhatsApp key** (a "token" is a long password that lets n8n send messages)
1. Open https://business.facebook.com/latest/settings and pick **Kaveri Lane Demo**.
2. Click **System users** (under Users), then **Add**. Name: `frontdesk-bot`. Role: **Admin**.
3. With `frontdesk-bot` selected, click **Assign assets**. Under Apps pick **Front Desk Test** and switch on **Manage app**. Under WhatsApp accounts pick your test account and switch on **full control**. Click **Assign assets**.
4. Click **Generate token**. App: **Front Desk Test**. Expiry: **Never** if offered. Tick `whatsapp_business_messaging` and `whatsapp_business_management`. Generate, then copy the token.
5. Open http://localhost:5678, then **Credentials**, then **WhatsApp token**.
6. **Name** box: `Authorization`. **Value** box: type `Bearer`, one space, then paste the token. Save.

Paste the token only into that Value box. Never into a chat, a file or a screenshot.

**Test**
1. On your phone, send a new message to the test number.
2. After about 1 minute, open the inbox. It should be there with a draft.
3. Click **Approve and send**. The reply should arrive on your phone.

- WhatsApp allows a free reply only within 24 hours of the person's last message.
- The test number can only message the up to 5 phones listed under "To" in Meta's "Step 1. Try it out" page.
- "Sent" means Meta accepted the message. Delivery and read ticks are not tracked.
- Messages that arrived before this update are not processed.

## Part 15: The new look
Nothing to install. Start Docker Desktop, open http://localhost:8080/inbox/ and press Ctrl + F5 once (this makes the browser fetch the new pages).

- The row of teeth is your last 16 messages. Lit ones are waiting. Click a tooth to open its message.
- After you approve, press **Next message** to go on.
- The small button left of the clinic name hides the list and brings it back. It remembers your choice.
- J and K on the keyboard move through the list. No key can send a reply.

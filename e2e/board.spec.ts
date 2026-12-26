import { expect, test } from "@playwright/test";
import { magicTokenHash, seedUserWithRoom } from "./supabase";

test("board renders for a signed-in user with a room", async ({ page }) => {
  const roomName = `E2E Room ${Date.now() % 100000}`;
  const { email } = await seedUserWithRoom(roomName);

  // Any Content-Security-Policy violation shows up as a console error.
  const cspErrors: string[] = [];
  page.on("console", (message) => {
    if (message.type() === "error" && /Content.Security.Policy/i.test(message.text())) {
      cspErrors.push(message.text());
    }
  });

  await page.goto(`/auth/confirm?token_hash=${await magicTokenHash(email)}&type=magiclink`);
  await expect(page).toHaveURL(/localhost:3000\/$/);

  await expect(page.getByRole("heading", { level: 1, name: roomName })).toBeVisible();
  await expect(page.getByText("(you)")).toBeVisible();
  await expect(page.getByText("No points yet this week. Be the hero.")).toBeVisible();
  await expect(page.getByRole("button", { name: "Update my status" }).first()).toBeVisible();

  // Give Realtime a moment to connect (its websocket is covered by the CSP).
  await page.waitForTimeout(1500);
  expect(cspErrors).toEqual([]);
});

import AxeBuilder from "@axe-core/playwright";
import { test, expect, type Page } from "@playwright/test";

export async function check(page: Page, region: string) {
  await test.step(region, async () => {
    await page.evaluate(async () => {
      const entering = document
        .getAnimations()
        .filter((animation) => Number.isFinite(animation.effect?.getComputedTiming().endTime));
      await Promise.allSettled(entering.map((animation) => animation.finished));
    });
    const { violations } = await new AxeBuilder({ page })
      .withTags(["wcag2a", "wcag2aa", "wcag21a", "wcag21aa", "wcag22aa"])
      .analyze();
    // Report selectors only. Avoid serializing form contents or private DOM text.
    const issues = violations.map(({ id, nodes }) => ({
      id,
      targets: nodes.map((n) => n.target.join(" ")),
    }));
    expect.soft(issues, region).toEqual([]);
  });
}

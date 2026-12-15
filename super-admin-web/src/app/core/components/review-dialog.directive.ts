import { AfterViewInit, Directive, ElementRef, inject, OnDestroy } from '@angular/core';

/** Dialogs live inside @if blocks. The browser handles focus, Escape and the backdrop. */
@Directive({ selector: 'dialog[gxReviewDialog]', standalone: true })
export class ReviewDialogDirective implements AfterViewInit, OnDestroy {
  private dialog = inject(ElementRef<HTMLDialogElement>).nativeElement;

  ngAfterViewInit() {
    this.dialog.showModal();
  }

  ngOnDestroy() {
    this.dialog.close();
  }
}
